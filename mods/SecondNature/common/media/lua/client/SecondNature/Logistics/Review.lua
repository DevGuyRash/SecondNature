-- The optional "before it starts" window, and the trash-can check on arrival: what would move, and the way to start it, change
-- it or leave. It is a Kit window (elements in the UI manager): it never pauses the game, and the job waits for nothing.
local Kit = require "SecondNature/Core/UI/Kit"
local Theme = require "SecondNature/Core/UI/Theme"
local Log = require "SecondNature/Core/Runtime/Log"
local Options = require "SecondNature/Logistics/Options"
local PlanList = require "SecondNature/Logistics/PlanList"
local Body = require "SecondNature/Core/Body/Body"

local log = Log.module("logistics")
local Review = { open = {} }

local choices = { confirmQuickMoves = "Don't ask before moving items", confirmQuickCleanup = "Don't ask before throwing things away",
    confirmBinReviews = "Don't ask at trash cans" }

local function survivor(view) return getSpecificPlayer(view.playerIndex) end

-- The list a controller player works in: the answers come first, as rows, since a list is all a controller reaches here.
local function setRows(view, rows)
    local index = view.playerIndex
    if index ~= nil and Body.onPad(getSpecificPlayer(index), index) then
        local head = {}
        local function answer(key, button, tone)
            if not button or not button:isVisible() then return end
            local run = view.actions[key]
            head[#head + 1] = { key = "pad." .. key, title = button.title, tone = button.enable == false and "faint" or tone,
                run = button.enable ~= false and function() run() end or nil }
        end
        answer("go", view.go, "accent"); answer("without", view.withoutBins, "bad"); answer("other", view.other, "accent")
        answer("cancel", view.cancel, "dim")
        for _, row in ipairs(rows) do head[#head + 1] = row end
        rows = head
    end
    view.rows:setRows(rows)
end

local function build(view, window, body)
    local options, plan = view.options, view.options.plan
    view.actions = { go = function() Review.accept(view) end, without = function() Review.accept(view, options.startWithoutBins) end,
        other = function() Review.alternative(view) end, cancel = function() window:close() end }
    local trash = options.kind == "bin" or (options.request and options.request.destination.kind == "trash")
    local site = { id = "logistics.review" }
    view.heading = Kit.label(body, "", "text", Theme.metrics().medium)
    view.sub = Kit.text(body, "", "dim")
    view.rows = Kit.rows(body, { id = "logistics.review", module = "logistics", player = view.playerIndex, background = true,
        onBack = function() window:close() end })
    window:setList(view.rows)
    if options.kind == "bin" then
        local bin = plan.bin
        view.heading:set("Empty this trash can?")
        local space = bin.capacity and bin.used and string.format("%.1f of %.1f full. ", bin.used, bin.capacity) or ""
        view.sub:set(space .. (#(plan.skipped or {}) > 0 and "It holds protected items, so it cannot be used."
            or "Everything in it now is deleted together with what you throw away."), #(plan.skipped or {}) > 0 and "warn" or "dim")
        view.rows.emptyText = "Nothing in it."
        view.plan = PlanList.rows(plan, { heading = "Already in there", tone = "bad" })
    else
        view.heading:set(options.heading or options.title)
        view.sub:set(options.notice or (PlanList.summary(plan) .. (trash and ". Thrown away items are gone for good." or ".")), options.notice and "warn" or "dim")
        view.rows.emptyText = plan.condense and (plan.condense.reason or "Your bags are already packed well.") or "Nothing here can be moved."
        view.plan = PlanList.rows(plan, { tone = trash and "bad" or nil })
    end
    local key = options.preference
    if key then
        view.skip = Kit.toggle(body, choices[key], false, nil, { id = "logistics.review", tooltip = "You can turn this back on in Logistics settings." })
    end
    local ready = options.kind == "bin" and plan.canApprove == true or (options.kind ~= "bin" and (#plan.moves > 0 or (plan.pending or 0) > 0))
    view.go = Kit.button(body, options.kind == "bin" and "Empty and continue" or trash and "Throw away" or "Start", function() Review.accept(view) end,
        { tone = trash and "danger" or "primary", id = site.id })
    view.go:setEnable(ready)
    if options.startWithoutBins then
        view.withoutBins = Kit.button(body, "Throw away, skip can checks", function() Review.accept(view, options.startWithoutBins) end,
            { tone = "danger", id = site.id, tooltip = "Does not stop to ask at trash cans, for this job only." })
        view.withoutBins:setEnable(ready)
    end
    view.other = Kit.button(body, options.kind == "bin" and "Use another can" or "Change...", function() Review.alternative(view) end,
        { tone = "plain", id = site.id })
    if not options.other then view.other:setVisible(false) end
    view.cancel = Kit.button(body, options.kind == "bin" and "Not now" or "Cancel", function() window:close() end, { tone = "ghost", id = site.id })
    -- (the rows come last: the answers a controller player reaches are the buttons just made)
    setRows(view, view.plan)
end

local function layout(view, window, body, width, height)
    if not view.rows then return end
    local m = Theme.metrics()
    local x, y, room = m.pad, m.pad, width - 2 * m.pad
    Kit.place(view.heading, x, y)
    y = y + m.mediumH + 4
    local textHeight = view.sub:measure(room)
    Kit.place(view.sub, x, y, room, textHeight)
    y = y + textHeight + m.gap
    local footer = height - m.button - m.pad
    local skipY = footer - ((view.skip or view.withoutBins) and (m.button + 4) or 0)
    Kit.place(view.rows, x, y, room, math.max(1, skipY - y - m.gap))
    if view.skip then Kit.place(view.skip, x, skipY) end
    Kit.place(view.cancel, x, footer)
    Kit.place(view.other, x + view.cancel.width + m.gap, footer)
    Kit.place(view.go, x + room - view.go.width, footer)
    if view.withoutBins then Kit.place(view.withoutBins, x + room - view.withoutBins.width, skipY) end
end

-- options: {kind = "plan" | "bin" | "condense", plan, title, heading, request, notice, preference, start = function(skip) -> ok, err,
--   startWithoutBins, other = function() -> ok, err}
function Review.show(playerIndex, options)
    if Review.open[playerIndex] then Review.open[playerIndex]:close() end
    local view = { playerIndex = playerIndex, options = options }
    local window
    window = Kit.window({ id = "logistics.review", title = options.title or "Review", width = 480, height = 420, minWidth = 400, minHeight = 300,
        player = playerIndex, closeOnDeath = true,
        build = function(w, body) build(view, w, body) end,
        layout = function(w, body, width, height) layout(view, w, body, width, height) end,
        onClose = function() if Review.open[playerIndex] == window then Review.open[playerIndex] = nil end end })
    view.window = window
    window.review = view
    Review.open[playerIndex] = window
    window:show()
    return window
end

function Review.fail(view, text)
    view.sub:set(text, "bad")
    view.window:layoutBody()
end

-- Start (or `start`, the other way to start) and, if the player asked not to be asked again, turn that setting off.
function Review.accept(view, start)
    local options = view.options
    local ok, err = (start or options.start)(view.skip and view.skip.on)
    log:event("review.answer", { answer = "start", ok = ok ~= nil and ok ~= false, error = err }, survivor(view))
    if not ok then Review.fail(view, tostring(err or "This could not start.")); return end
    local saved = true
    if view.skip and view.skip.on then
        Options.set(options.preference, false)
        saved = Options.get(options.preference) == false
    end
    view.window:close()
    -- The job runs either way; the player should know the window will ask again.
    if not saved then require("SecondNature/Logistics/UI").say(view.playerIndex, "Started, but the setting could not be saved") end
end

function Review.alternative(view)
    local ok, err = view.options.other()
    if ok == nil and err then Review.fail(view, tostring(err)); return end
    view.window:close()
end

function Review.closeAll()
    local active = {}
    for _, window in pairs(Review.open) do active[#active + 1] = window end
    for _, window in ipairs(active) do window:close() end
end

return Review
