-- The one place menus, buttons and keys go through to start work or open a window. Nothing here registers at load:
-- `UI.install()` makes the module's own registrations (the job key, the per-frame window upkeep and the clean-up when a
-- world ends) through Hooks. Every function takes the player's number as the menu or button event gave it.
local App = require "SecondNature/Logistics/App"
local Sort = require "SecondNature/Core/Lang/Sort"
local Main = require "SecondNature/Logistics/MainWindow"
local JobBar = require "SecondNature/Logistics/JobBar"
local Review = require "SecondNature/Logistics/Review"
local AreaPicker = require "SecondNature/Logistics/AreaPicker"
local PlanList = require "SecondNature/Logistics/PlanList"
local StorageView = require "SecondNature/Logistics/StorageView"
local Watch = require "SecondNature/Core/Items/Watch"
local Describe = require "SecondNature/Logistics/Describe"
local Options = require "SecondNature/Logistics/Options"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"
local Settings = require "SecondNature/Core/Data/Settings"
local Safe = require "SecondNature/Core/Lang/Safe"
local Body = require "SecondNature/Core/Body/Body"
local Presence = require "SecondNature/Core/Body/Presence"
local Tables = require "SecondNature/Core/Lang/Tables"

local log = Log.module("logistics")

local UI = { visits = {} }

-- A short message to the player, as the game's own halo text over the survivor.
UI.say = require("SecondNature/Logistics/Say").to

-- The player a call is for: the one it names, else the one at the controls (a key or a settings button carries none).
local function seat(playerIndex)
    if playerIndex ~= nil then return playerIndex end
    local body = Body.fromInput()
    return body and body.num or nil
end
UI.seat = seat

function UI.open(playerIndex, page, context)
    playerIndex = seat(playerIndex)
    if playerIndex == nil or Hooks.isOff("logistics") then return nil end
    return Main.show(playerIndex, page, context)
end

function UI.showJob(playerIndex, problem)
    playerIndex = seat(playerIndex)
    if playerIndex == nil then return nil end
    local bar = JobBar.show(playerIndex, problem)
    bar.pinned = true
    return bar
end

local function begin(app, plan, options)
    local ok, err = app:start(plan, { reviewBins = options and options.reviewBins })
    if not ok then log:warn("start.refused", { reason = err }, app.player) end
    return ok, err
end

-- Deleting what the player carries is always confirmed.
local function deletesCarried(app, request)
    if request.destination.kind ~= "trash" then return false end
    return request.scope == "inventory" or request.includeInventory == true
        or (request.scope == "container" and request.sourceContainer ~= nil and app.world:owns(request.sourceContainer))
end

-- A toolbar button pressed again resumes its job, or leaves it running.
local function continues(playerIndex, app, request)
    local found, outcome, err = app:again(request)
    if not found then return false end
    log:event(outcome and "continues" or "continues.refused", { job = request.shortcutIntent, outcome = outcome, reason = err }, app.player)
    if not outcome then UI.say(playerIndex, err); return true, nil, err end
    return true, true, outcome
end

-- A job for certain items, as one for their kinds, which the planner can show and change.
local function editable(app, request)
    if not request.only then return request end
    local result, types, seen = {}, {}, {}
    Tables.assign(result, request)
    Watch.eachCarried(app.player, function(item)
        local fullType = tostring(item:getFullType())
        if request.only[tostring(item:getID())] and not seen[fullType] then seen[fullType] = true; types[#types + 1] = fullType end
    end)
    result.only, result.title, result.shortcutIntent = nil, nil, nil
    result.filter = { all = false, ids = {}, types = types }
    result.destination = {}
    for key, value in pairs(request.destination) do if key ~= "near" then result.destination[key] = value end end
    return result
end

-- Runs a request. Nothing disturbs the job in progress until there is something to do and the player has agreed to any
-- review they asked for. `options`: label and origin (what was pressed, for the log), quiet, area, and `trace` (an
-- trace the caller opened and ends itself).
function UI.act(playerIndex, request, options)
    playerIndex, options = seat(playerIndex), options or {}
    local app, err = App.get(playerIndex)
    if not app then return nil, err end
    local player = app.player
    local trace, owned = options.trace, false
    if not trace then
        trace = log:begin(options.origin or "api", { ask = options.label or "request", request = Describe.request(request) }, player)
        owned = true
    end
    -- The trace ends with this call: a started job goes on under a trace of its own.
    local function done(...)
        if owned then trace:finish(...) end
        return ...
    end
    local found, ok, outcome = continues(playerIndex, app, request)
    if found then
        done("continued", { outcome = outcome })
        return ok, outcome, "continued"
    end
    if options.area and not request.area then
        local picker
        picker, err = AreaPicker.start(playerIndex, function(area)
            log:event("area", { picked = area and (area.x1 .. "," .. area.y1 .. ".." .. area.x2 .. "," .. area.y2) or "cancelled" }, player)
            if not area then return end
            request.area = area
            options.area = nil
            options.trace = nil
            UI.act(playerIndex, request, options)
        end)
        if not picker then UI.say(playerIndex, err) end
        done("area", { picked = picker ~= nil })
        return picker, err
    end
    local plan
    plan, err = app:preview(request)
    if not plan then
        log:warn("refused", { reason = err }, player)
        if not options.quiet then UI.say(playerIndex, err) end
        done("refused", { reason = err })
        return nil, err
    end
    if #plan.moves == 0 and (plan.pending or 0) == 0 then
        local first = plan.skipped and plan.skipped[1]
        local reason = first and (#plan.skipped == 1 and (tostring(first.itemName) .. ": " .. tostring(first.reason))
            or (#plan.skipped .. " items stay put. " .. tostring(first.reason))) or "Nothing to move"
        log:event("end", { state = "nothing-to-do", reason = reason }, player)
        if not options.quiet then UI.say(playerIndex, reason) end
        done("nothing", { reason = reason })
        return true, reason, "nothing"
    end
    app:rememberSetup(request)
    local wanted, preference = App.reviewPreference(request)
    if not wanted and not deletesCarried(app, request) then
        local ok2
        ok2, err = begin(app, plan)
        if not ok2 and not options.quiet then UI.say(playerIndex, err) end
        done(ok2 and "started" or "refused", { reason = err })
        return ok2, err, "started"
    end
    done("review", { preference = wanted and preference or nil })
    return Review.show(playerIndex, { kind = "plan", plan = plan, request = request, preference = wanted and preference or nil,
        title = "Logistics", heading = plan.label,
        start = function() return begin(app, plan) end,
        startWithoutBins = request.destination.kind == "trash" and App.reviewPreference(nil, true)
            and function() return begin(app, plan, { reviewBins = false }) end or nil,
        other = function() UI.open(playerIndex, "plan", { request = editable(app, request) }); return true end })
end

-- Puts away what is carried and has a place at hand. The button and the menu are the same job.
function UI.putAway(playerIndex, origin)
    playerIndex = seat(playerIndex)
    local app, err = App.get(playerIndex)
    if not app then return nil, err end
    local trace = log:begin(origin or "api", { ask = "Put Away" }, app.player)
    app.world:forgetGlance()
    local only, count = {}, 0
    for _, entry in ipairs(app.world:putAway()) do only[tostring(entry.item:getID())], count = true, count + 1 end
    if count == 0 then
        log:event("end", { state = "nothing-to-do" }, app.player)
        UI.say(playerIndex, "Nothing you carry has a place here")
        trace:finish("nothing")
        return true
    end
    local ok, result, kind = UI.act(playerIndex, { shortcutIntent = "put-away", scope = "inventory", includeInventory = false, includeBags = true,
        filter = { all = true, ids = {}, types = {} }, only = only, title = "Put away what I carry", sourceLabels = {},
        destination = { kind = "labels", labels = {}, near = app.world:nearHere() } }, { trace = trace })
    trace:finish(kind or "done")
    return ok, result, kind
end

function UI.condense(playerIndex)
    playerIndex = seat(playerIndex)
    local app, err = App.get(playerIndex)
    if not app then return nil, err end
    local player = app.player
    local trace = log:begin("toolbar.condense", { ask = "condense" }, player)
    local found, continued, outcome = continues(playerIndex, app, { shortcutIntent = "condense" })
    if found then trace:finish("continued"); return continued, outcome end
    local plan
    plan, err = app:previewCondense()
    if not plan then
        log:warn("refused", { reason = err }, player)
        UI.say(playerIndex, err)
        trace:finish("refused", { reason = err })
        return nil, err
    end
    if #plan.moves == 0 and (plan.pending or 0) == 0 then
        local reason = plan.condense and plan.condense.reason or "Your bags are already packed well"
        log:event("end", { state = "nothing-to-do", reason = reason }, player)
        UI.say(playerIndex, reason, true)
        trace:finish("nothing", { reason = reason })
        return true
    end
    local wanted, preference = App.reviewPreference(nil)
    if not wanted then
        local ok
        ok, err = begin(app, plan)
        if not ok then UI.say(playerIndex, err) end
        trace:finish(ok and "started" or "refused", { reason = err })
        return ok, err
    end
    trace:finish("review")
    return Review.show(playerIndex, { kind = "condense", plan = plan, preference = preference, title = "Logistics",
        heading = "Condense bags", start = function() return begin(app, plan) end,
        other = function() UI.open(playerIndex, "settings"); return true end })
end

function UI.showBinReview(playerIndex)
    playerIndex = seat(playerIndex)
    local app, err = App.get(playerIndex)
    if not app then return nil, err end
    local status = app.jobs:status()
    UI.visits[playerIndex] = { app = app, id = status.reviewId }
    local plan
    plan, err = app:reviewBin()
    if not plan then UI.say(playerIndex, err); return nil, err end
    return Review.show(playerIndex, { kind = "bin", plan = plan, preference = "confirmBinReviews", title = "Logistics",
        start = function(skip) return app:approveBin(plan, skip and { reviewBins = false } or nil) end,
        other = function() return app:rejectBin(plan) end })
end

-- A full picture for a bug report: who, where, what is around, what is saved. Returns the log file's path.
function UI.snapshot(playerIndex)
    local app = App.get(playerIndex)
    local player = getSpecificPlayer(playerIndex)
    local trace = log:begin("settings", { ask = "snapshot" }, player)
    log:event("snapshot", { version = getCore():getVersion(), screen = getCore():getScreenWidth() .. "x" .. getCore():getScreenHeight() }, player)
    local mods = getActivatedMods and getActivatedMods()
    if mods then
        local names = {}
        for index = 0, mods:size() - 1 do names[#names + 1] = tostring(mods:get(index)) end
        log:event("snapshot.mods", { active = table.concat(names, ",") }, player)
    end
    local changed = {}
    for name, default in pairs(Options.defaults) do changed[#changed + 1] = name .. "=" .. tostring(Options.get(name)) end
    Sort.sort(changed)
    log:event("snapshot.options", { values = table.concat(changed, ",") }, player)
    if app then
        local status = app:status()
        log:event("snapshot.job", { state = status.state, label = status.label, done = status.done, total = status.total,
            reason = status.reason, previous = status.previous and status.previous.label }, player)
        for _, page in ipairs({ getPlayerInventory(playerIndex), getPlayerLoot(playerIndex) }) do
            for index, button in ipairs(page and page.backpacks or {}) do
                log:event("snapshot.container", { pane = page.onCharacter and "inventory" or "loot", icon = index,
                    state = Log.describe.container(button.inventory, player) }, player)
                local items = button.inventory and button.inventory:getItems()
                for at = 0, math.min(60, items and items:size() or 0) - 1 do
                    log:event("snapshot.item", { state = Log.describe.item(items:get(at), player) }, player)
                end
            end
        end
        for _, entry in ipairs(app.world:storages()) do
            log:event("snapshot.label", { key = entry.key, name = entry.name, labels = table.concat(entry.labels, "+"), order = entry.order,
                tiles = entry.tiles, loaded = entry.container ~= nil }, player)
        end
        for _, bin in ipairs(app.world:knownBins()) do
            log:event("snapshot.bin", { at = bin.key, holds = bin.capacity, away = bin.away }, player)
        end
        log:event("snapshot.saved", { vehicle = app.state.vehicle and app.state.vehicle.script,
            lootList = Describe.request({ filter = app:getChecklist(), destination = {} }) }, player)
    end
    trace:finish("done")
    Log.flush()
    return log:path()
end

function UI.closeAll()
    Main.closeAll()
    Review.closeAll()
    AreaPicker.closeAll()
    JobBar.closeAll()
    StorageView.closeAll()
    UI.visits = {}
end

-- Every frame: the title and icon upkeep, the job strip of each local player, and the review of a trash can that needs
-- the player.
function UI.tick()
    local enabled = Options.get("jobBar")
    local live = {}
    for body in Body.locals() do
        local playerIndex = body.num
        local app = App.peek(playerIndex)
        if app and not Safe.call(body.character, "isDead") then
            live[playerIndex] = true
            local status = app.jobs:status()
            JobBar.tick(playerIndex, app, enabled, status)
            if status.state == "needs_review" and status.reviewId ~= nil and Presence.acting(body) ~= "typing" then
                local visit = UI.visits[playerIndex]
                if not visit or visit.app ~= app or visit.id ~= status.reviewId then UI.showBinReview(playerIndex) end
            end
        end
    end
    -- A strip whose session is gone (the survivor died, or there is none yet) has nothing to control: out of sight.
    for playerIndex, bar in pairs(JobBar.bars) do
        if not live[playerIndex] and bar:isVisible() then bar:setVisible(false); bar.pinned = false end
    end
end

-- The job key: the job while there is one, otherwise the planner. The body is the player at the keyboard.
function UI.onJobKey(body)
    local playerIndex = body and body.num
    if playerIndex == nil then return end
    local app = App.get(playerIndex)
    if not app then return end
    local status = app:status()
    if app:active() or status.previous or (status.recovery and status.recovery.blocking) then
        local bar = JobBar.bars[playerIndex]
        if bar and bar:isVisible() and bar.pinned then bar:hide(); bar.pinned = false else UI.showJob(playerIndex) end
    elseif Main.open[playerIndex] and Main.open[playerIndex]:isVisible() then Main.open[playerIndex]:close()
    else UI.open(playerIndex, "plan") end
end

-- Whether one of this module's windows takes the Escape that was just pressed: an Escape that closes one is not a press to
-- stop work. A window takes it only when the pointer is over it or something in it has the keyboard (`attended`, the
-- window's own question), so with the planner open and the pointer elsewhere the Escape is still the game's.
function UI.escapeGuard(playerIndex)
    if AreaPicker.open[playerIndex] then return true end
    for _, window in ipairs({ Main.open[playerIndex] or false, Review.open[playerIndex] or false }) do
        if window and window:isVisible() and window:attended() then return true end
    end
    return false
end

function UI.install()
    -- An Escape that closes one of this module's windows is not a press to stop work (GameWindows asks).
    require("SecondNature/Logistics/GameWindows").escapeGuard = UI.escapeGuard
    Hooks.on("logistics", "OnTick", UI.tick, "ui.tick", { rest = false })
    Settings.onKey("logistics.currentJob", UI.onJobKey)
    -- Loading a save empties the game's window list; ours must not think they are still shown.
    Hooks.on("logistics", "OnGameStart", UI.closeAll, "ui.start")
    Hooks.on("logistics", "OnDisconnect", UI.closeAll, "ui.disconnect")
    Hooks.on("logistics", "OnMainMenuEnter", UI.closeAll, "ui.menu")
end

UI.Main, UI.JobBar, UI.Review, UI.AreaPicker, UI.PlanList = Main, JobBar, Review, AreaPicker, PlanList
return UI
