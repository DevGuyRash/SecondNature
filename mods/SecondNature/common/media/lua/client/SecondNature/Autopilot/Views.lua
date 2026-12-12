-- Turns live state into rows. Nothing here draws or stores anything: a section
-- appears only while it has something to say.
local Controller = require "SecondNature/Autopilot/Controller"
local Books = require "SecondNature/Autopilot/Books"
local Decisions = require "SecondNature/Autopilot/DecisionHistory"
local Jobs = require "SecondNature/Autopilot/Jobs"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Options = require "SecondNature/Autopilot/Options"
local Preferences = require "SecondNature/Autopilot/Preferences"
local Progress = require "SecondNature/Autopilot/Progress"
local Registry = require "SecondNature/Autopilot/Registry"
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local Tiers = require "SecondNature/Autopilot/TierTargets"
local Wellness = require "SecondNature/Autopilot/WellnessInfo"
local Clock = require "SecondNature/Autopilot/Clock"
local Dashboard = require "SecondNature/Autopilot/Dashboard"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"
local Safe = require "SecondNature/Core/Lang/Safe"
local Text = require "SecondNature/Core/Lang/Text"
Dashboard.register(require "SecondNature/Autopilot/Cards/Wounds")
Dashboard.register(require "SecondNature/Autopilot/Cards/Nutrition")
Dashboard.register(require "SecondNature/Autopilot/Cards/Moodles")
Dashboard.register(require("SecondNature/Autopilot/SkillDecay").card)

local Views = {}
local colors = Theme.colors

local function head(rows, text, right) rows[#rows + 1] = {kind="head", text=text, right=right} end
local function gap(rows, height) rows[#rows + 1] = {kind="gap", height=height} end

local function elapsed(ms)
    local s = math.floor((ms or 0) / 1000)
    if s >= 3600 then return string.format("%dh %02dm", math.floor(s / 3600), math.floor(s / 60) % 60) end
    return string.format("%dm %02ds", math.floor(s / 60), s % 60)
end

local waiting = {manual=true, between=true, resuming=true, recovering=true, ["recovery-paused"]=true, seated=true}

-- What it is doing, then why, without repeating itself.
local function activity(status)
    local label = status.decisionLabel or status.message or "Working"
    local detail
    if status.guard then
        -- What is wrong, in one line, instead of a general word about safety.
        return Look.plain(status.message) or label, nil, colors.warn
    end
    for _, text in ipairs({status.careWaiting and status.message or status.decisionDetail or "", status.message or ""}) do
        local plain = Look.plain(text)
        if plain and plain ~= label and not detail then detail = plain end
    end
    -- Coloured by what was decided, not only the phase: a blocked practice
    -- while resting is a warning, not a success.
    local tone = Views.codeTone(status.decisionCode) or (status.careWaiting or waiting[status.phase]) and colors.warn or colors.good
    return label, detail, tone
end

-- A moodle's hover: the game's own name and description for this level (a
-- mod such as AllInfo may write what it does into that description), how
-- strong it is, and the stat behind it as a share of that stat's range.
function Views.moodleTip(player, need, tone)
    local moodles = player:getMoodles()
    local lines = {{{need.label, tone}, {"  level " .. need.level .. " of 4", colors.faint}}}
    local description = Safe.read(function() return moodles:getMoodleDescriptionString(need.kind) end)
    -- Its own line breaks kept: a mod may list what the moodle does, a line each.
    if type(description) == "string" then
        for piece in (description:gsub("<[Bb][Rr]%s*/?>", "\n"):gsub("<LINE>", "\n") .. "\n"):gmatch("(.-)\n") do
            local text = Look.plain(piece)
            if text then lines[#lines + 1] = {{text, colors.text}} end
        end
    end
    local stat = need.stat and CharacterStat and CharacterStat[need.stat]
    local value = stat and Safe.read(function() return player:getStats():get(stat) end)
    local top = stat and Safe.read(function() return stat:getMaximumValue() end)
    if type(value) == "number" and type(top) == "number" and top > 0 then
        local name = need.stat:sub(1, 1) .. need.stat:sub(2):lower()
        lines[#lines + 1] = {{name .. " ", colors.dim}, {string.format("%d%%", math.floor(value / top * 100 + 0.5)), tone},
            {need.stat == "ENDURANCE" and " left" or "", colors.dim}}
    end
    local good = Safe.read(function() return moodles:getGoodBadNeutral(need.kind) end)
    if good == 2 then lines[#lines + 1] = {{"Second Nature looks after this need while Autopilot runs.", colors.faint}} end
    return Theme.rich(lines)
end

local function chips(rows, player)
    local list = {}
    for _, need in ipairs(Jobs.needs(player)) do
        local tone = need.level >= 3 and colors.bad or need.level == 2 and colors.warn or colors.dim
        list[#list + 1] = {text=need.label, icon=Look.moodle(need.id), color=tone,
            tipRich=need.kind and Views.moodleTip(player, need, tone == colors.dim and colors.text or tone) or nil}
    end
    if #list > 0 then rows[#rows + 1] = {kind="chips", chips=list} end
end

-- One bar for each skill the running job trains (its entry says which).
local function skillBars(rows, status)
    for _, skill in ipairs(Registry.all("training")) do
        local kind = skill.id
        local progress = status.progress and status.progress[kind]
        if progress and Registry.trained(status, skill) then
            local change = Progress.change(status.startProgress and status.startProgress[kind], progress)
            local gain = change and (change.amount and (Progress.number(change.amount) .. " XP") or (change.levels .. " level")) or nil
            rows[#rows + 1] = {kind="bar", label=Registry.skillName(kind) .. " " .. progress.level,
                right=progress.capped and "Max" or nil,
                rightSpans=not progress.capped and {{Progress.number(progress.current), colors.text},
                    {" / " .. Progress.number(progress.required) .. " XP", colors.dim}} or nil,
                fraction=progress.capped and 1 or progress.fraction, color=skill.color or colors.warn,
                gain=gain and ((change.positive and "+" or "") .. gain), loss=change and not change.positive}
            -- At this session's pace, how long to the next level (real time).
            local elapsed = status.elapsed
            if change and change.amount and change.amount > 0 and elapsed and elapsed >= 120000 and not progress.capped then
                local minutes = math.ceil((progress.required - progress.current) / (change.amount / elapsed) / 60000)
                local spans = minutes > 7 * 1440 and {{"Over a week", colors.text}, {" real", colors.faint}}
                    or {{"About ", colors.dim}, {Clock.real(minutes * 60), colors.text}, {" real", colors.faint}}
                spans[#spans + 1] = {" to level ", colors.dim}
                spans[#spans + 1] = {tostring(progress.level + 1), colors.text}
                spans[#spans + 1] = {" at this pace.", colors.dim}
                rows[#rows + 1] = {kind="text", spans=spans, text=Theme.joinSpans(spans), color=colors.dim}
            end
        end
    end
end

-- What each activity of a plan is doing, in words: the method and its pace while it runs, or why it waits,
-- then anything it could not put back exactly. One line each, in the colours of the other rows.
local function planRows(rows, status)
    local plan = status.plan
    if not plan then return end
    for _, entry in ipairs(plan.entries) do
        local name = Registry.skillName(entry.id) or entry.id
        local spans = {{name .. ": ", colors.dim}}
        local current = plan.current and plan.current.id == entry.id and plan.current
        if entry.status == "done" then
            spans[#spans + 1] = {"Done", colors.good}
        elseif current then
            spans[#spans + 1] = {tostring(current.label), colors.text}
            if current.perMinute then
                spans[#spans + 1] = {", about " .. Progress.number(math.floor(current.perMinute + 0.5)) .. " XP a minute", colors.dim}
            end
        elseif entry.status == "waiting" or entry.status == "blocked" then
            spans[#spans + 1] = {"Waiting: ", colors.warn}
            spans[#spans + 1] = {Look.plain(entry.reason) or "nothing to practise with yet", colors.dim}
        else
            spans[#spans + 1] = {entry.reason and Look.plain(entry.reason) or "Next", colors.dim}
        end
        rows[#rows + 1] = {kind="text", spans=spans, text=Theme.joinSpans(spans), color=colors.dim}
        -- Its skill book, as a chip under it: the volume read and the multiplier it set, or the one to read next.
        if entry.book then
            rows[#rows + 1] = {kind="chips", chips={{text=entry.book.text, color=entry.book.tone or colors.dim,
                tipRich="A skill book sets an XP multiplier for the skill's levels: Vol 1 for levels 1 and 2, Vol 2 for 3 and 4, and so on. "
                    .. "The multiplier ends at the top of the volume's levels. Books are read where they lie and put back."}}}
        end
    end
    -- A rider is a line under the plan only while it works: what it uses is what a craft of the plan made.
    for _, rider in ipairs(plan.riders or {}) do
        local current = plan.current and plan.current.id == rider.id and plan.current
        if current then
            local spans = {{(Registry.skillName(rider.id) or rider.id) .. " with what " .. (Registry.skillName(rider.producer) or rider.producer)
                .. " made: ", colors.dim}, {tostring(current.label), colors.text}}
            rows[#rows + 1] = {kind="text", spans=spans, text=Theme.joinSpans(spans), color=colors.dim}
        end
    end
    if plan.restoring then
        rows[#rows + 1] = {kind="text", text="Putting everything back as it was.", color=colors.dim}
    end
    for _, text in ipairs(plan.notes or {}) do
        rows[#rows + 1] = {kind="text", bullet=true, text=Look.plain(text), color=colors.warn}
    end
end

-- Things the player may want to act on. Empty most of the time.
local function notices(player, status, report, startError, said)
    local list = {}
    -- spans: the same sentence in colour; text still decides what repeats.
    local function add(text, color, spans)
        text = Look.plain(text)
        if not text or said and said[text] then return end
        for _, row in ipairs(list) do if row.text == text then return end end
        list[#list + 1] = {kind="text", bullet=true, text=text, spans=spans, color=color or colors.warn}
    end
    add(startError, colors.bad)
    if status.active then
        for _, alert in ipairs(status.alerts or {}) do if not (said and said[alert.id]) then add(alert.text, colors.bad) end end
        add(status.aidNotice, colors.bad)
        add(status.kitchen and status.kitchen.notice, colors.warn)
        if not (said and (said.food or said.water)) then add(status.careNotice) end
        add(status.painNotice)
    end
    add(status.returnNotice, nil, Look.placeSpans(status.returnNotice, colors.warn))
    add(status.restoreWaiting and (status.restoreWaiting:sub(1, 1):upper() .. status.restoreWaiting:sub(2)), colors.warn)
    -- Borrowing is routine while a job runs; it matters when it is left over.
    if not status.active then
        for _, loan in ipairs(Controller.loans(player)) do
            add("Still borrowed: " .. loan.name .. ", from " .. loan.from .. ".", colors.dim,
                {{"Still borrowed: ", colors.dim}, {loan.name, colors.text}, {", from ", colors.dim}, {loan.from, colors.text}, {".", colors.dim}})
        end
    end
    if Tiers.providerMismatch and Tiers.providerMismatch() then
        add("This Lifestyle version has not been checked. Tier goals and Mindfulness relief are off until it is.")
    end
    if not status.active and report then
        if (report.food or 0) + (report.nearbyFood or 0) == 0 then add("No food known nearby.", colors.dim) end
        if (report.water or 0) + (report.nearbyWater or 0) == 0 then add("No safe drink known nearby.", colors.dim) end
    end
    return list
end

local function appendNotices(rows, list)
    if #list == 0 then return end
    gap(rows, 4)
    head(rows, "Worth knowing")
    for _, row in ipairs(list) do rows[#rows + 1] = row end
end

-- Recovery's own part: who it thinks is at the controls, how long the known
-- supplies last, and what would go wrong first.
local function outlookRows(rows, player, status)
    local outlook = Controller.outlook(player)
    if not outlook then return nil end
    local function tone(hours) return hours < 12 and colors.bad or hours < 24 and colors.warn or colors.text end
    rows[#rows + 1] = {kind="columns", label="Lasts up to (real time)", color=colors.dim, cells={{text="Carried"}, {text="Known"}}}
    rows[#rows + 1] = {kind="columns", label="Food", cells={{text=outlook.carriedFood, color=tone(outlook.carriedFoodHours)},
        {text=outlook.food, color=tone(outlook.foodHours)}}}
    if outlook.cook then
        rows[#rows + 1] = {kind="text", text="Known food includes about " .. outlook.cook .. " that needs cooking.", color=colors.dim}
    end
    rows[#rows + 1] = {kind="columns", label="Drink", cells={{text=outlook.carriedWater, color=tone(outlook.carriedWaterHours)},
        outlook.endlessWater and {text="Running tap", color=colors.good} or {text=outlook.water, color=tone(outlook.waterHours)}}}
    local shown, said = 0, {farewell=true}
    for _, issue in ipairs(outlook.issues) do
        if shown < 4 then
            shown = shown + 1
            said[issue.id], said[issue.text] = true, true
            rows[#rows + 1] = {kind="text", bullet=true, text=issue.text,
                color=issue.severity >= 3 and colors.bad or issue.severity == 2 and colors.warn or colors.dim}
        end
    end
    if shown == 0 then rows[#rows + 1] = {kind="text", text="Nothing known would stop it looking after the survivor.", color=colors.good} end
    return said
end

-- The plan editor, in place of the Start list: tick the activities in the order they should run, how far each
-- goes, how the plan chooses between them, then start it. Nothing here pauses anything.
function Views.planEditor(window, rows)
    local draft = window.planDraft
    head(rows, "Plan")
    rows[#rows + 1] = {kind="text", text="Tick the activities to train, in the order they should run. Autopilot looks after needs first and breaks off any of them.", color=colors.dim}
    gap(rows, 4)
    local at = {}
    for index, id in ipairs(draft.ids) do at[id] = index end
    for _, row in ipairs(Jobs.plannable(window.player)) do
        local entry = row.entry
        if row.ok then
            rows[#rows + 1] = {kind="setting", label=entry.title .. (at[entry.id] and ("  (" .. at[entry.id] .. ")") or ""), tipRich=entry.summary,
                icon=Theme.icon(entry.icon), toggle=at[entry.id] ~= nil, run=function() window:togglePlanned(entry.id) end}
            if at[entry.id] then
                rows[#rows + 1] = {kind="setting", label="    Train to level", value=tostring(draft.goals[entry.id] or 10),
                    tipRich="Click to change: each click goes up one level, from 10 back to 1.",
                    run=function() window:nextPlanGoal(entry.id) end}
            end
        else
            rows[#rows + 1] = {kind="setting", label=entry.title, value=row.reason or "Cannot be started now", valueColor=colors.warn,
                icon=Theme.icon(entry.icon), disabled=true}
        end
    end
    if #draft.ids > 1 then
        rows[#rows + 1] = {kind="setting", label="Choose the next by", value=Jobs.policyLabel(draft.policy),
            tipRich="Click to change. " .. (function() for _, p in ipairs(Jobs.policies) do if p.id == draft.policy then return p.help end end end)(),
            run=function() window:nextPlanPolicy() end}
    end
    gap(rows, 4)
    rows[#rows + 1] = {kind="buttons", buttons={
        {text="Start plan", color=#draft.ids > 0 and colors.good or colors.dim, onClick=function() window:startPlan() end,
            tipRich="Autopilot looks after the survivor and trains these when nothing needs doing."},
        {text="Cancel", color=colors.dim, onClick=function() window:closePlanEditor() end},
    }}
end

function Views.now(window)
    local player, status, rows = window.player, window.status, {}
    Views.glances(rows, window, true)
    if status.active or status.switching then
        local label, detail, tone = activity(status)
        rows[#rows + 1] = {kind="title", text=Jobs.title(status), right=status.elapsed and elapsed(status.elapsed),
            color=Registry.color(Registry.shown(status)) or colors.accent,
            icon=Theme.icon(Registry.icon(Registry.shown(status)) or Look.defaultIcon)}
        gap(rows, 4)
        rows[#rows + 1] = {kind="text", text=label, color=tone, tight=detail ~= nil}
        -- A practice that is simply running needs no second sentence.
        if Registry.isWorkPhase(status.phase) then detail = nil end
        if detail then rows[#rows + 1] = {kind="text", text=detail, color=colors.dim} end
        local goal = status.tierGoal
        if goal then
            local current = goal.current and goal.current > 0 and Tiers.label(goal.kind, goal.current) or "none yet"
            local spans = {{"Goal: ", colors.dim}, {Tiers.label(goal.kind, goal.target) or "moodle tier", Theme.accent("tier")}, {" (now ", colors.dim},
                {current, goal.current and goal.current > 0 and colors.text or colors.faint}, {")", colors.dim}}
            rows[#rows + 1] = {kind="text", color=Theme.accent("tier"), spans=spans, text=Theme.joinSpans(spans)}
        end
        local cycle = status.mode == "both" and status.cycle
        if cycle and Registry.isWorkPhase(cycle.due) and status.phase ~= cycle.due then
            local gate = cycle.gates and cycle.gates[cycle.due]
            local spans = {{"Next: ", colors.dim}, {Registry.skillName(cycle.due), Registry.color(cycle.due) or colors.text}}
            local reason = gate and not gate.ready and Look.plain(gate.reason)
            if reason then spans[#spans + 1] = {" - ", colors.dim}; spans[#spans + 1] = {reason, colors.warn} end
            rows[#rows + 1] = {kind="text", spans=spans, text=Theme.joinSpans(spans), color=colors.dim}
        end
        gap(rows, 2)
        skillBars(rows, status)
        planRows(rows, status)
        chips(rows, player)
        local said
        local kitchen = status.kitchen
        if kitchen and kitchen.progress and kitchen.on then
            rows[#rows + 1] = {kind="bar", label="On the stove: " .. (Look.plain(kitchen.dish) or "food"),
                rightSpans={{tostring(math.floor(kitchen.progress * 100)), colors.text}, {"% cooked", colors.dim}},
                fraction=kitchen.progress, color=colors.warn}
        end
        if status.mode == "recovery" then
            gap(rows, 4)
            said = outlookRows(rows, player, status)
            gap(rows, 4)
            rows[#rows + 1] = {kind="setting", label=status.away and "Looking after everything" or "Helping while you play",
                value=status.away and "I am back" or "I am going AFK", valueColor=status.away and colors.warn or colors.accent,
                run=function() Controller.setAway(player, not status.away); window:invalidate() end,
                tipRich="Away: it also walks for small needs, practises for relief, sleeps in bed, fills bottles and warns you out loud. "
                    .. "It starts by itself after " .. Options.awayLabel() .. " without input; moving or a key ends it."}
            -- Beside it: what happens when zombies come while you are away.
            local danger = Options.choice("dangerAway")
            rows[#rows + 1] = {kind="setting", label=Options.windowText.dangerAway[1], value=danger.short or danger.label, chevron=true,
                tipRich=danger.help, run=function() window:openChoiceMenu("dangerAway") end}
        end
        gap(rows, 4)
        rows[#rows + 1] = {kind="buttons", buttons={
            {text="Stop", color=colors.bad, onClick=function() Jobs.stop(player, "window") end,
                tipRich="Stops Second Nature and its own action only. Anything you or another mod queued keeps going."},
            {text="Switch", menu=true, color=colors.dim, onClick=function() window:openSwitchMenu() end,
                tipRich="Change to another job without stopping first."},
        }}
        Views.glances(rows, window, false)
        appendNotices(rows, notices(player, status, window.report, window.startError, said))
        return rows
    end
    local jobs, unavailable = Jobs.list(player, status)
    chips(rows, player)
    if status.phase == "stopped" or status.phase == "complete" then
        rows[#rows + 1] = {kind="text", text=Look.plain(status.message) or "", color=status.phase == "complete" and colors.good or colors.dim}
        gap(rows, 2)
    end
    if unavailable then rows[#rows + 1] = {kind="text", text=unavailable, color=colors.warn} end
    if window.planDraft then
        Views.planEditor(window, rows)
        appendNotices(rows, notices(player, status, window.report, window.startError))
        return rows
    end
    if #jobs > 0 then
        head(rows, "Start")
        gap(rows, 5)
        local choresShown
        for _, job in ipairs(jobs) do
            if job.chore and not choresShown then
                choresShown = true
                gap(rows, 5)
                head(rows, "Chores")
                gap(rows, 5)
            end
            rows[#rows + 1] = {kind="job", title=job.title, sub=job.disabled and job.reason or job.sub,
                subSpans=not job.disabled and job.subSpans or nil, chevron=job.menu,
                tone=job.disabled and colors.warn or job.tone and colors[job.tone], disabled=job.disabled, fraction=job.fraction,
                color=job.color, icon=Theme.icon(job.icon),
                run=not job.disabled and function() window:chooseJob(job) end or nil}
        end
        if #Jobs.plannable(player) > 1 then
            rows[#rows + 1] = {kind="setting", label="Plan several activities", value="Choose", chevron=true, icon=Theme.icon(Look.defaultIcon),
                tipRich="Choose which to train, how far, and in what order. Autopilot runs them when nothing needs doing.",
                run=function() window:openPlanEditor() end}
        end
    end
    -- Skills trained by hand lately that it has no practice for: all it can do is read their books.
    local untrained = Books.untrained(player, Clock.wallMs())
    if #untrained > 0 then
        gap(rows, 5)
        head(rows, "Skills it can only read for")
        gap(rows, 5)
        for _, skill in ipairs(untrained) do
            rows[#rows + 1] = {kind="job", title=skill.title, sub="No practice for it yet. " .. skill.text, disabled=true,
                tone=colors.dim, color=colors.dim, icon=Theme.icon(skill.id)}
        end
    end
    Views.glances(rows, window, false)
    appendNotices(rows, notices(player, status, window.report, window.startError))
    return rows
end

local supplyRows = {
    {label="Food", own="food", near="nearbyFood", need="food"}, {label="Drink", own="water", near="nearbyWater", need="water"},
    {label="Reading", own="literature", near="nearbyLiterature", need="boredom"}, {label="Painkillers", own="pain", near="nearbyPain", need="pain"},
}

function Views.supplies(window)
    local player, report, rows = window.player, window.report or {}, {}
    local range = Preferences.range(player)
    local needed = {}
    for _, need in ipairs(Jobs.needs(player)) do needed[need.id] = true end
    local nearLabel = range == "carried" and "Nearby (not used)" or (report.place and report.place.short) or "Nearby"
    rows[#rows + 1] = {kind="columns", label="Known supplies", color=colors.dim, cells={{text="Carried"}, {text=nearLabel}}}
    for _, row in ipairs(supplyRows) do
        local own, near = report[row.own] or 0, report[row.near] or 0
        local empty = own == 0 and (near == 0 or range == "carried")
        rows[#rows + 1] = {kind="columns", label=row.label, color=empty and needed[row.need] and colors.bad or colors.text, cells={
            {text=tostring(own), color=own > 0 and colors.text or colors.faint},
            {text=tostring(near), color=near > 0 and range ~= "carried" and colors.text or colors.faint}}}
    end
    if (report.unknownContainers or 0) > 0 then
        rows[#rows + 1] = {kind="text", text=report.unknownContainers .. " containers have not been looked into.", color=colors.dim,
            spans={{tostring(report.unknownContainers), colors.text}, {" containers have not been looked into.", colors.dim}}}
    end
    gap(rows, 4)
    rows[#rows + 1] = {kind="setting", label="Look for supplies", value=Views.rangeLabel(range), chevron=true,
        run=function() window:openRangeMenu() end}
    if range == "walk" then
        rows[#rows + 1] = {kind="setting", label="Search radius", value=Options.searchRadius() .. " tiles", chevron=true,
            run=function() window:openRadiusMenu() end}
    end
    rows[#rows + 1] = {kind="buttons", buttons={{text="Look again", onClick=function() window:lookAgain() end,
        tipRich="Re-read known contents now. Does not walk, collect or search anything."}}}
    local loans = Controller.loans(player)
    if #loans > 0 then
        head(rows, "Borrowed")
        for _, loan in ipairs(loans) do rows[#rows + 1] = {kind="columns", label=loan.name, cells={{text=""}, {text=loan.from}}} end
        if window.status.returnNotice then
            rows[#rows + 1] = {kind="text", text=window.status.returnNotice, color=colors.warn, spans=Look.placeSpans(window.status.returnNotice, colors.warn)}
        end
    end
    local warnings = report.warnings or {}
    if #warnings > 0 then
        head(rows, "Worth knowing")
        for _, warning in ipairs(warnings) do rows[#rows + 1] = {kind="text", bullet=true, text=warning, color=colors.dim} end
    end
    return rows
end

function Views.rangeLabel(id)
    for _, entry in ipairs(Preferences.ranges) do if entry.id == id then return entry.label end end
end

-- The colour a decision stands out in, or nil for an ordinary step (the
-- caller's own colour). One rule for the Log tab and the Now tab: the level.
function Views.codeTone(code)
    local level = Decisions.level(code)
    if level == "error" or level == "warn" or level == "success" then return Theme.levels[level] end
end

function Views.log(window)
    local rows = {}
    rows[#rows + 1] = {kind="buttons", buttons={
        {text="Copy report", onClick=function() window:copyReport() end,
            tipRich="Copy the current state and recent events to the clipboard for a bug report."},
        {text="Detail: " .. Options.logLabel(), menu=true, onClick=function() window:openChoiceMenu("logLevel") end},
    }}
    if window.copied then rows[#rows + 1] = {kind="text", text=window.copied, color=colors.good} end
    if Options.logLevel() > 1 then
        rows[#rows + 1] = {kind="text", text="Full log: Zomboid/Lua/" .. log:path(), color=colors.faint,
            spans={{"Full log: ", colors.faint}, {"Zomboid/Lua/" .. log:path(), colors.dim}}}
    else rows[#rows + 1] = {kind="text", text="The log file is off.", color=colors.faint} end
    local entries = Controller.recentDecisions(window.player)
    head(rows, "Recent decisions")
    if #entries == 0 then rows[#rows + 1] = {kind="text", text="Nothing yet. Start a job.", color=colors.dim} end
    for _, entry in ipairs(entries) do
        local level = entry.level or Decisions.level(entry.code)
        -- A stripe marks what stands out (an error, a warning, a success); an
        -- ordinary step or a wait has none.
        local stands = level == "error" or level == "warn" or level == "success"
        rows[#rows + 1] = {kind="entry", clock=entry.clock, text=entry.label, detail=entry.reason or entry.message,
            color=Theme.levels[level], stripe=stands and Theme.levels[level] or nil, quiet=level == "noise"}
    end
    return rows
end

local cautions = {["Trade-offs"]=true, ["Early stops"]=true, ["Multiplayer"]=true, ["Version"]=true}
local topics = {Meditation="meditation", Mindfulness="meditation", Yoga="yoga", Zen="yoga", Lessons="recovery"}

function Views.guide(window)
    local rows = {}
    local sections = Wellness.guide(window.player, window.status and window.status.progress)
    local chosen = sections[1]
    for _, section in ipairs(sections) do if section.title == window.topic then chosen = section end end
    if not chosen then return {{kind="text", text=Tiers.lifestylePresent() and "No guide available for this Lifestyle version." or "The guide covers Lifestyle: Hobbies Yoga and Meditation. Autopilot needs no setup.", color=colors.dim}} end
    window.topic = chosen.title
    local buttons = {}
    for _, section in ipairs(sections) do
        local c = Registry.color(topics[section.title] or "meditation")
        buttons[#buttons + 1] = {text=section.title, color=section == chosen and c or colors.faint,
            onClick=function() window.topic = section.title; window:invalidate(true) end}
        if #buttons == 3 then rows[#rows + 1] = {kind="buttons", buttons=buttons}; buttons = {} end
    end
    if #buttons > 0 then rows[#rows + 1] = {kind="buttons", buttons=buttons} end
    local accent = Registry.color(topics[chosen.title] or "meditation")
    if chosen.subtitle then rows[#rows + 1] = {kind="text", text=chosen.subtitle, color=accent} end
    for _, line in ipairs(chosen.lines) do
        local label, detail = line:match("^([^:]+):%s+(.+)$")
        if label and #label <= 44 then
            rows[#rows + 1] = {kind="text", text=label, color=cautions[label] and colors.warn or accent, tight=true}
            rows[#rows + 1] = {kind="text", text=detail, indent=10}
        else rows[#rows + 1] = {kind="text", text=line} end
    end
    return rows
end

local function toggle(window, rows, id, icon)
    local option, text = Options.option(id), Options.windowText[id]
    rows[#rows + 1] = {kind="setting", label=text[1], tipRich=text[2], toggle=option:getValue() == true, icon=icon,
        run=function() Options.set(id, option:getValue() ~= true); window:invalidate() end}
end

local function choice(window, rows, id, icon)
    local entry, text = Options.choice(id), Options.windowText[id]
    rows[#rows + 1] = {kind="setting", label=text[1], value=entry.short or entry.label, chevron=true, icon=icon,
        tipRich=entry.help or text[2], run=function() window:openChoiceMenu(id) end}
end

-- The slider of Options > Mods (a whole percent from 25 to 100) as a row: its value in force, and a menu of steps that sets the
-- same value through the window's one writer. A value the slider holds between the steps is listed and ticked as it is.
local function chance(window, rows, id, icon)
    local text, now = Options.windowText[id], Options.minChance()
    rows[#rows + 1] = {kind="setting", label=text[1], value=now .. "%", chevron=true, icon=icon, tipRich=text[2],
        run=function()
            local entries, current = {}, Options.minChance()
            for _, percent in ipairs(Options.chanceMenu()) do
                entries[#entries + 1] = {id=id .. "." .. percent, label=percent == 100 and "100%: never fails" or percent .. "%",
                    checked=percent == current, run=function() window:setOption(id, percent) end}
            end
            window:choose(entries)
        end}
end

-- Tones (good, warn, bad, muted) are colours of the same name.
local tones = colors

local function count(rows, label, value, color)
    local some = (value or 0) > 0
    rows[#rows + 1] = {kind="columns", label=label, color=some and colors.text or colors.dim,
        cells={{text=""}, {text=tostring(value or 0), color=some and (color or colors.text) or colors.faint}}}
end

-- The kitchen at a glance: what can cook, what there is to cook, where it keeps.
function Views.kitchen(window)
    local player, status, summary, rows = window.player, window.status or {}, window.kitchen, {}
    -- The same reader as the Now tab's bar: the cooking entry's.
    local skill = Registry.get("cooking")
    local cooking = skill and Registry.progress(player, skill)
    if cooking then
        rows[#rows + 1] = {kind="bar", label=Registry.skillName("cooking") .. " " .. cooking.level, color=skill.color or colors.warn,
            right=cooking.capped and "Max" or nil,
            rightSpans=not cooking.capped and {{Progress.number(cooking.current), colors.text}, {" / " .. Progress.number(cooking.required) .. " XP", colors.dim}} or nil,
            fraction=cooking.capped and 1 or cooking.fraction}
    end
    local dish = status.kitchen
    if dish and dish.progress and dish.on then
        rows[#rows + 1] = {kind="bar", label="On the stove: " .. (Look.plain(dish.dish) or "food"),
            rightSpans={{tostring(math.floor(dish.progress * 100)), colors.text}, {"% cooked", colors.dim}}, fraction=dish.progress, color=colors.warn}
    end
    if not Options.cookMeals() then
        rows[#rows + 1] = {kind="text", text="Autopilot does not cook while " .. Options.windowText.recoveryCook[1] .. " is off.", color=colors.warn}
    end
    if not summary then
        rows[#rows + 1] = {kind="text", text="Looking around the kitchen...", color=colors.dim}
        return rows
    end
    head(rows, "Heat", "within " .. summary.radius .. " tiles")
    if #summary.heats == 0 then
        rows[#rows + 1] = {kind="text", text="No stove, microwave, grill, fireplace or campfire nearby.", color=colors.dim}
    end
    local fires = false
    for _, heat in ipairs(summary.heats) do
        fires = fires or heat.fueled
        local where = ", " .. heat.tiles .. (heat.tiles == 1 and " tile" or " tiles") .. ": "
        rows[#rows + 1] = {kind="text", bullet=true, color=tones[heat.tone] or colors.text,
            text=Text.capital(heat.name) .. where .. heat.state,
            spans={{Text.capital(heat.name), colors.text}, {where, colors.dim}, {heat.state, tones[heat.tone] or colors.text}}}
    end
    head(rows, "Food")
    count(rows, "Raw, to cook", summary.raw)
    if summary.soon > 0 then count(rows, "Rots within " .. summary.soonDays .. " days", summary.soon, colors.warn) end
    count(rows, "Ready to eat", summary.ready)
    count(rows, "In the freezer", summary.frozen)
    head(rows, "Could make now")
    if not summary.dishes then
        rows[#rows + 1] = {kind="text", text="Dishes are off: turn on " .. Options.windowText.recoverySoup[1] .. " below.", color=colors.dim}
    elseif #summary.dishes == 0 then
        rows[#rows + 1] = {kind="text", text="No dish yet: " .. (summary.reason or "nothing nearby fits a recipe") .. ".", color=colors.dim}
    else
        for _, dish in ipairs(summary.dishes) do
            local detail = ", " .. dish.count .. (dish.count == 1 and " ingredient" or " ingredients") .. (dish.heat and (", on the " .. dish.heat) or ", no cooking")
            rows[#rows + 1] = {kind="text", bullet=true, color=colors.text,
                text=dish.name .. " in " .. dish.base .. detail,
                spans={{dish.name, colors.text}, {" in ", colors.dim}, {dish.base, colors.text}, {detail, colors.dim}}}
        end
        if (summary.more or 0) > 0 then rows[#rows + 1] = {kind="text", text="And " .. summary.more .. " more.", color=colors.dim} end
    end
    if summary.crafts and #summary.crafts > 0 then
        local more = (summary.moreCrafts or 0) > 0 and (" and " .. summary.moreCrafts .. " more") or ""
        rows[#rows + 1] = {kind="text", text="Crafts it could do: " .. table.concat(summary.crafts, ", ") .. more .. ".", color=colors.dim}
    end
    head(rows, "Keeping cold")
    count(rows, "Powered fridges", summary.fridges)
    count(rows, "Powered freezers", summary.freezers)
    if fires then
        head(rows, "For a fire")
        count(rows, "Wood", summary.wood)
        count(rows, "Paper and twigs", summary.tinder)
        count(rows, "Lighters and matches", summary.starters)
    end
    head(rows, "Settings")
    toggle(window, rows, "autocookGuard")
    toggle(window, rows, "recoveryCook")
    toggle(window, rows, "recoverySoup")
    toggle(window, rows, "recoveryRotten")
    choice(window, rows, "cookTraining")
    choice(window, rows, "dietGoal")
    return rows
end

local function tiles(window, rows, id, list)
    local value, text = tonumber(Options.option(id):getValue()) or 0, Options.windowText[id]
    rows[#rows + 1] = {kind="setting", label=text[1], tipRich=text[2], value=value == 0 and "Off" or (value .. " tiles"), chevron=true,
        run=function() window:openTilesMenu(id, list) end}
end

-- Where a walking search looks: shown only when walking for supplies is on, and each row only when
-- the rows above it leave it something to decide (floor caps for a whole-building search, the car and
-- building distances when trips may go outside).
function Views.searchRows(window, rows)
    choice(window, rows, "searchScope")
    if Options.searchScope() == "building" then
        choice(window, rows, "searchFloorsUp")
        choice(window, rows, "searchFloorsDown")
    end
    choice(window, rows, "searchArea")
    choice(window, rows, "outdoorTrips")
    if Options.outdoorTrips() ~= "never" then
        tiles(window, rows, "vehicleDistance", {0, 5, 10, 15, 20, 30})
        toggle(window, rows, "searchBuildings")
        if Options.searchBuildings() then tiles(window, rows, "buildingDistance", {5, 10, 15, 20, 30, 40}) end
    end
    toggle(window, rows, "moveQuietly")
end

function Views.settings(window)
    local player, rows = window.player, {}
    head(rows, "Training")
    choice(window, rows, "cyclePolicy")
    choice(window, rows, "roamDistance")
    -- First Aid practice: each with its own picture, the stop only while the glass loop is on.
    toggle(window, rows, "firstAidBandage", Theme.game("Item_Bandage"))
    toggle(window, rows, "firstAidGlass", Theme.game("Item_Glass_Broken"))
    if Options.glassLoop() then choice(window, rows, "firstAidGlassHealth", Look.moodle("health")) end
    choice(window, rows, "stationFuel", Theme.game("Item_Charcoal"))
    toggle(window, rows, "craftKeepsakes", Theme.game("Item_Tongs"))
    -- Mechanics: the lowest chance, broken parts left on, and the repair only while they are.
    chance(window, rows, "mechanicsMinChancePercent", Theme.game("Item_Wrench"))
    toggle(window, rows, "mechanicsKeepBroken", Theme.game("Item_EngineDoor"))
    if Options.keepBroken() then toggle(window, rows, "mechanicsRepairFirst", Theme.game("Item_BlowTorch")) end
    for _, group in ipairs(Options.minimumGroups()) do
        rows[#rows + 1] = {kind="setting", label=group.label, value=group.summary, chevron=true, tipRich=group.help,
            run=function() window:openMinimumMenu(group.id) end}
    end
    head(rows, "Care")
    local range = Preferences.range(player)
    rows[#rows + 1] = {kind="setting", label="Look for supplies", value=Views.rangeLabel(range), chevron=true,
        run=function() window:openRangeMenu() end}
    if range == "walk" then
        rows[#rows + 1] = {kind="setting", label="Search radius", value=Options.searchRadius() .. " tiles", chevron=true,
            run=function() window:openRadiusMenu() end}
        Views.searchRows(window, rows)
    end
    toggle(window, rows, "practiceCare")
    head(rows, "Autopilot")
    choice(window, rows, "dietGoal")
    choice(window, rows, "recoveryAway")
    choice(window, rows, "dangerAway")
    for _, id in ipairs(Options.autopilotToggles) do
        toggle(window, rows, id)
        if id == "recoveryCook" then choice(window, rows, "cookTraining") end
    end
    head(rows, "Autopilot when idle")
    for _, id in ipairs(Options.idleToggles) do toggle(window, rows, id) end
    -- Only skills that could start for this survivor, and any already on so they can be turned off.
    local offered = {}
    local startable = {}
    for _, row in ipairs(Jobs.plannable(player)) do startable[row.entry.id] = row.ok end
    for _, entry in ipairs(IdleTraining.offered()) do
        if startable[entry.id] or IdleTraining.goal(entry.id) > 0 then offered[#offered + 1] = entry end
    end
    if #offered > 0 then
        head(rows, "Idle training")
        rows[#rows + 1] = {kind="text", text="Skills Autopilot trains when everything is looked after and you are away from the controls, up to the level you choose. Everything is put back as it was. Nothing is on until you choose it.", color=colors.dim}
        for _, entry in ipairs(offered) do
            local goal = IdleTraining.goal(entry.id)
            rows[#rows + 1] = {kind="setting", label=entry.title, value=goal == 0 and "Off" or ("To level " .. goal),
                valueColor=goal > 0 and colors.good or nil, tipRich="Click to change: off, then level 1 up to 10. " .. (entry.summary or ""),
                run=function() window:nextIdleTrain(entry.id) end}
        end
    end
    head(rows, "Body")
    choice(window, rows, "foodTooltip")
    choice(window, rows, "foodHover")
    head(rows, "Window and menu")
    rows[#rows + 1] = {kind="setting", label="Open and close key", value=window.capturing and (window.keyTaken and (window.keyTaken .. " is in use. Try another") or "Press a key, Esc to cancel")
        or Options.windowKeyLabel(),
        valueColor=window.capturing and colors.warn or nil, run=function() window:beginCapture() end,
        tipRich="Right click menus keep working without a key."}
    toggle(window, rows, "defaultWindowKey")
    toggle(window, rows, "generalContextMenu")
    head(rows, "Multiplayer")
    toggle(window, rows, "autoRejoin")
    choice(window, rows, "rejoinDelay")
    choice(window, rows, "rejoinInterval")
    choice(window, rows, "rejoinFor")
    toggle(window, rows, "rejoinInstallMods")
    toggle(window, rows, "rejoinStart")
    toggle(window, rows, "rejoinAutopilot")
    head(rows, "Diagnostics")
    choice(window, rows, "logLevel")
    return rows
end


-- The Body tab: what is coming up across every card, then each card.
function Views.body(window)
    local player, rows = window.player, {}
    local collected = Views.collect(window)
    if #collected == 0 then
        rows[#rows + 1] = {kind="text", text="Nothing to show for this survivor yet.", color=colors.dim}
        return rows
    end
    -- A card in danger (bleeding) comes before anything else, the timeline included.
    local urgent, calm = {}, {}
    for _, entry in ipairs(collected) do
        local list = entry.pill and entry.pill.urgent and urgent or calm
        list[#list + 1] = entry
    end
    local function cards(list)
        for _, entry in ipairs(list) do
            local card, pill = entry.card, entry.pill
            -- A timeline-only card speaks in Coming up and nowhere else.
            if not card.timelineOnly then
                -- Something dangerous never stays folded away.
                local folded = Preferences.folded(player, card.id) and not (pill and pill.urgent)
                rows[#rows + 1] = {kind="card", title=card.title, collapsed=folded,
                    pill=pill and {text=pill.text, color=tones[pill.tone] or colors.dim},
                    color=pill and tones[pill.tone] or colors.dim, label=card.id,
                    run=function() Preferences.setFolded(player, card.id, not folded); window:invalidate(true) end}
                if not folded and card.rows then
                    local ok, err = pcall(card.rows, window, entry.model, rows)
                    if not ok then log:detail("ui.card", {"card", card.id, "part", "rows", "error", tostring(err)}, player) end
                end
                gap(rows, 8)
            end
        end
    end
    cards(urgent)
    local events = Dashboard.timeline(collected, 24 * 60)
    if #events > 0 then
        head(rows, "Coming up", "next 24 in-game hours")
        local all = {}
        for index, event in ipairs(events) do
            local g, r = Clock.parts(event.minutes)
            all[#all + 1] = {{g, colors.text}, {" (" .. r .. " real)", colors.faint}, {": ", colors.dim}, {event.text, tones[event.tone] or colors.text}}
            if index <= 5 then
                local game, realTime = Clock.parts(event.minutes)
                rows[#rows + 1] = {kind="event", text=event.text, rightSpans={{game, colors.text}, {" (" .. realTime .. " real)", colors.faint}},
                    color=tones[event.tone] or colors.dim, tipRich=Clock.tip(event.minutes)}
            end
        end
        if #events > 5 then
            rows[#rows + 1] = {kind="text", text="And " .. (#events - 5) .. " more.", color=colors.dim, tipRich=Theme.rich(all)}
        end
        gap(rows, 6)
    end
    cards(calm)
    return rows
end

-- What the cards have to say, read once per refresh (the window clears it)
-- for every part of the view that asks.
function Views.collect(window)
    if not window.collected then window.collected = Dashboard.collect(window.player, window) end
    return window.collected
end

-- The Now tab's line per card that has something worth knowing.
-- urgent: true for the lines that go first (a wound bleeding), false for the rest.
local function glances(rows, window, urgent)
    local list = {}
    for _, entry in ipairs(Views.collect(window)) do
        if entry.glance and (entry.glance.urgent == true) == urgent then list[#list + 1] = entry end
    end
    if #list == 0 then return end
    if not urgent then gap(rows, 4); head(rows, "Body") end
    for _, entry in ipairs(list) do
        local g = entry.glance
        local buttons = {{text="Open", color=colors.dim, tipRich="See it in the Body tab.",
            onClick=function() window.focusCard = entry.card.id; window:show("body") end}}
        -- Something to do about it, right here (stop the bleeding).
        if g.action then table.insert(buttons, 1, {text=g.action.text, color=tones[g.tone], tipRich=g.action.tipRich,
            disabled=g.action.disabled, onClick=g.action.onClick}) end
        rows[#rows + 1] = {kind="wound", title=g.text, titleSpans=g.spans, color=tones[g.tone], buttons=buttons}
    end
    if urgent then gap(rows, 4) end
end
Views.glances = glances

Views.order = {
    {id="now", title="Now"}, {id="body", title="Body"}, {id="supplies", title="Supplies"}, {id="kitchen", title="Kitchen"}, {id="log", title="Log"},
    {id="guide", title="Guide"}, {id="hud", title="HUD"}, {id="settings", title="Settings"},
}

-- The HUD tab: the HUD settings window, and the few settings worth having at
-- hand (each declared once in HudSettings). Changes show on the panels at once.
function Views.hud(window)
    local Hud = require "SecondNature/Autopilot/Hud/Hud"
    local HudSettings = require "SecondNature/Autopilot/Hud/HudSettings"
    local player, rows = window.player, {}
    local num = player:getPlayerNum()
    local function changed(key, value) Hud.set(player, key, value); window:invalidate() end
    head(rows, "On screen")
    rows[#rows + 1] = {kind="setting", label="HUD settings", value="Open", chevron=false,
        tipRich="Every HUD setting: which stats show and in what order, warning lines, layout, look and the body figure, with the panels as a live preview.",
        run=function() Hud.openSettings(player, "stats") end}
    if HudSettings.get(num, "hidden") == true then
        rows[#rows + 1] = {kind="setting", label="Hidden with the HUD key", tipRich="Every panel is hidden until the key is pressed again.",
            value="Show", chevron=false, run=function() changed("hidden", nil) end}
    end
    for _, key in ipairs({"vitals", "body", "onlyProblems", "lock"}) do
        local entry = HudSettings.byKey[key]
        local value = HudSettings.get(num, key)
        if entry.kind == "toggle" then
            rows[#rows + 1] = {kind="setting", label=entry.label, tipRich=entry.tip, toggle=value == true,
                run=function() changed(key, value ~= true) end}
        else
            rows[#rows + 1] = {kind="setting", label=entry.label, tipRich=entry.tip, value=HudSettings.label(key, value), chevron=true,
                run=function()
                    local entries = {}
                    for _, choice in ipairs(entry.choices) do
                        entries[#entries + 1] = {id=key .. "." .. tostring(choice[1]), label=choice[2], checked=choice[1] == value,
                            run=function() changed(key, choice[1]) end}
                    end
                    window:choose(entries)
                end}
        end
    end
    local key = Options.hudKey and Options.hudKey() or 0
    rows[#rows + 1] = {kind="text", color=colors.faint, text=key ~= 0 and ("Show or hide: " .. tostring(getKeyName and getKeyName(key) or key) .. ".")
        or "A key to show or hide the HUD can be set in Options, Mods, Second Nature."}
    rows[#rows + 1] = {kind="text", color=colors.faint, text="On the panels: hold to move, drag the corner to resize, click a heading to fold it, right-click for options."}
    return rows
end

-- A report a player can paste: what it is, what it is doing, what it did.
function Views.report(player, status)
    local Describe = require("SecondNature/Core/Runtime/Log").describe
    local lines = {"Second Nature report", "mode=" .. tostring(status.mode) .. " active=" .. tostring(status.active)
        .. " phase=" .. tostring(status.phase) .. " message=" .. tostring(status.message), Describe.player(player)}
    for _, entry in ipairs(Controller.recentDecisions(player)) do
        lines[#lines + 1] = (entry.clock or "") .. " " .. entry.label .. (entry.reason and (" - " .. entry.reason) or "")
            .. (entry.message and (" - " .. entry.message) or "")
    end
    for _, line in ipairs(log:recent(80, nil, player)) do lines[#lines + 1] = line end
    return table.concat(lines, "\n")
end

return Views
