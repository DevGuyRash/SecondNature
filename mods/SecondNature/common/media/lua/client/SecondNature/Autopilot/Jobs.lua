-- What Second Nature can do for this survivor right now. The window and the
-- right-click menu both read this list, so a job that makes no sense in the
-- current situation is missing from both, and a blocked one says why in both.
local Handles = require "SecondNature/Autopilot/Handles"
local Controller = require "SecondNature/Autopilot/Controller"
local Preferences = require "SecondNature/Autopilot/Preferences"
local Progress = require "SecondNature/Autopilot/Progress"
local Registry = require "SecondNature/Autopilot/Registry"
local Tiers = require "SecondNature/Autopilot/TierTargets"
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local Safe = require "SecondNature/Core/Lang/Safe"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Books = require "SecondNature/Autopilot/Books"

local Jobs = {}

-- How a plan chooses the next activity, in the order the editor offers them.
Jobs.policies = {
    {id="alternate", label="Take turns", help="Switches after each turn, in the order you ticked them."},
    {id="lowest", label="Behind first", help="Trains whichever is at the lowest level, counting progress to the next."},
    {id="closest", label="Nearest to done first", help="Trains whichever is closest to level 10, counting progress to the next."},
    {id="sequential", label="One after another", help="Finishes the first before starting the next."},
}

function Jobs.policyLabel(id)
    for _, policy in ipairs(Jobs.policies) do if policy.id == id then return policy.label end end
end

-- The activities a plan can hold, each with whether it could start now and why not.
function Jobs.plannable(player)
    local list = {}
    for _, entry in ipairs(Registry.all("training")) do
        if Registry.isPlannable(entry.id) then
            local ok, reason = Controller.check(player, "plan", entry.id)
            list[#list + 1] = {entry=entry, ok=ok == true, reason=Look.plain(reason)}
        end
    end
    return list
end

-- Starts what the editor built: the ticked activities, their goal levels and the policy.
function Jobs.startPlan(player, draft)
    if #draft.ids == 0 then return false, "Tick at least one activity." end
    -- The plan's resume string (Runner.spec): entries, each with =level when it is not 10, then the policy.
    local items = {}
    for _, id in ipairs(draft.ids) do items[#items + 1] = id .. (draft.goals[id] and ("=" .. draft.goals[id]) or "") end
    return Jobs.launch(player, "plan", table.concat(items, ",") .. "|" .. draft.policy)
end

function Jobs.title(status)
    local goal = status.tierGoal
    if Registry.tierKind(status.mode) then
        return "Reach " .. (goal and Tiers.label(goal.kind, goal.target) or "a moodle tier")
    end
    local name = Registry.title(status.cooking and "cooking" or status.mode) or Theme.brand
    if status.plan and status.plan.ids and status.plan.explicit ~= false then
        local names = {}
        for _, id in ipairs(status.plan.ids) do names[#names + 1] = Registry.title(id) or id end
        name = table.concat(names, " and ")
    end
    return status.backgroundPractice and (name .. " practice") or name
end

local needs = {
    -- Each need, its moodle, and the stat the moodle reads.
    {"water","THIRST","THIRST"}, {"food","HUNGRY","HUNGER"}, {"fatigue","TIRED","FATIGUE"}, {"endurance","ENDURANCE","ENDURANCE"},
    {"boredom","BORED","BOREDOM"}, {"pain","PAIN","PAIN"}, {"stress","STRESS","STRESS"}, {"unhappiness","UNHAPPY","UNHAPPINESS"},
    {"panic","PANIC","PANIC"},
}

-- Only moodles the game is showing. Labels are the game's own, so they are
-- translated and always agree with the icons on the right of the screen.
function Jobs.needs(player)
    local result, moodles = {}, player.getMoodles and player:getMoodles()
    if not moodles or not MoodleType then return result end
    for _, row in ipairs(needs) do
        local kind = MoodleType[row[2]]
        local level = kind and moodles:getMoodleLevel(kind) or 0
        if level > 0 then
            local label = moodles.getMoodleDisplayString and Look.plain(moodles:getMoodleDisplayString(kind)) or row[1]
            result[#result + 1] = {id=row[1], level=level, label=label, kind=kind, stat=row[3]}
        end
    end
    return result
end

-- A menu option's tooltip: what the job does, or in amber why it cannot start.
function Jobs.tip(menu, option, title, text, blocked)
    if not option or not text then return end
    local tooltip = ISToolTip:new()
    tooltip:initialise()
    tooltip:setName(title)
    tooltip.description = blocked and Theme.rich({{{text, Theme.colors.warn}}}) or text
    if menu then tooltip:setContextMenu(menu) end
    option.toolTip = tooltip
end

-- A tier is offered only when it is unlocked and not already active.
function Jobs.tiers(player, status, kind)
    local result, mode = {}, Registry.tierMode(kind)
    if not mode then return result end
    if not Tiers.providerCompatible() or not Tiers.wellnessEnabled() then return result end
    local current, skill = Tiers.current(player, kind), tonumber(status[kind])
    if current == nil or skill == nil then return result end
    for _, entry in ipairs(Tiers.choices(kind)) do
        if entry.tier > current and Tiers.clamp(kind, entry.tier, skill) == entry.tier then
            result[#result + 1] = {mode=mode.id, kind=kind, tier=entry.tier, label=entry.label}
        end
    end
    return result
end

-- The level and XP, as text and as spans (the level in the text colour).
local function skillText(status, kind)
    local progress = status.progress and status.progress[kind]
    local colors = Theme.colors
    if not progress then
        local level = "Level " .. tostring(status[kind] or 0)
        return level, nil, {{level, colors.text}}
    end
    if progress.capped then return "Level 10. Practises while you are idle", nil, {{"Level 10", colors.text}, {". Practises while you are idle", colors.dim}} end
    local level = "Level " .. progress.level
    local xp = string.format(", %s of %s XP", Progress.number(math.floor(progress.current)), Progress.number(progress.required))
    return level .. xp, nil, {{level, colors.text}, {xp, colors.dim}}
end

-- ok and reason are the Controller's answer for this job, when already asked.
local function add(list, player, status, job, ok, reason)
    if ok == nil then ok, reason = Controller.check(player, job.mode or job.id, job.tier) end
    if not ok and job.id ~= "tier" then job.disabled, job.reason = true, Look.plain(reason) end
    job.color = job.color or Registry.color(job.id)
    job.icon = job.icon or Registry.icon(job.id)
    -- A plan is Autopilot with chosen activities: they are what is running, and Autopilot alone stays a way to switch to.
    local planned = false
    for _, id in ipairs(status.plan and status.plan.ids or {}) do if id == job.id then planned = true end end
    -- Cooking is Autopilot asked to cook: it is the running job, and Autopilot a way to switch back to.
    job.running = status.active and (planned or job.id == "cooking" and status.cooking
        or status.mode == job.id and not status.plan and not status.cooking) or nil
    list[#list + 1] = job
end

-- Autopilot's row: the needs showing now, as words and as coloured spans.
function Jobs.recoveryRow(player, status)
    local present, words = Jobs.needs(player), {}
    local colors = Theme.colors
    local spans = {{"Looks after: ", colors.dim}}
    local shown = math.min(3, #present)
    for index = 1, shown do
        local need = present[index]
        words[#words + 1] = need.label
        -- Each moodle in the colour its chip has; the comma with its word, so
        -- the two are measured as one.
        spans[#spans + 1] = {need.label:lower() .. (index < shown and "," or ""), need.level >= 3 and colors.bad or need.level == 2 and colors.warn or colors.text}
        if index < shown then spans[#spans + 1] = {" ", colors.dim} end
    end
    return {sub=#words > 0 and ("Looks after: " .. table.concat(words, ", "):lower()) or "Looks after the survivor while you play or are away",
        subSpans=#words > 0 and spans or nil}
end

-- A Start row's text, colour and bar from its entry: its own describe, else
-- its level and XP, held back by Lifestyle's verdict where there is one.
local function describe(player, status, entry, gate)
    if entry.describe then return entry.describe(player, status) end
    if not entry.skills then return {sub=entry.summary} end
    local sub, tone, subSpans = skillText(status, entry.id)
    local progress = status.progress and status.progress[entry.id]
    if gate and not gate.ready then
        local word = gate.temporary and "Rests first: " or entry.readsFirst and gate.kind == "boredom" and "Reads first: " or "Blocked: "
        local reason = Look.plain(gate.reason) or "Lifestyle's requirements are not met"
        sub = sub .. ". " .. word .. reason
        subSpans[#subSpans + 1] = {". ", Theme.colors.dim}
        subSpans[#subSpans + 1] = {word, word == "Blocked: " and Theme.colors.bad or Theme.colors.warn}
        subSpans[#subSpans + 1] = {reason, Theme.colors.dim}
        tone = "warn"
    end
    return {sub=sub, subSpans=subSpans, tone=tone, fraction=progress and not progress.capped and progress.fraction or nil}
end

local function addEntry(list, player, status, row, gate)
    local entry = row.entry
    local job = describe(player, status, entry, gate)
    -- What the skill's book is doing for it: "Vol 2 read, x2.5 until level 4", "Reads Vol 3 next (upstairs)".
    local book = entry.skills and Books.line(player, entry.skills[1])
    if book then
        job.sub = ((job.sub and job.sub ~= "") and (job.sub .. ". ") or "") .. book.text
        if job.subSpans then
            job.subSpans[#job.subSpans + 1] = {". ", Theme.colors.dim}
            for _, span in ipairs(book.spans) do job.subSpans[#job.subSpans + 1] = span end
        end
    end
    job.id, job.mode, job.title = entry.id, entry.id, entry.title
    job.chore = entry.kind == "chore" or nil
    add(list, player, status, job, row.ok, row.reason)
end

-- Chores sit after everything else, under their own heading: the same rows, the same list, in the order they were declared.
local function choresLast(list)
    local first, chores = {}, {}
    for _, job in ipairs(list) do
        if job.chore then chores[#chores + 1] = job else first[#first + 1] = job end
    end
    for _, job in ipairs(chores) do first[#first + 1] = job end
    return first
end

-- Whether an entry shows in the list right now: its own offer, where it has one.
local function offered(entry, status)
    return not entry.offer or entry.offer(status)
end

function Jobs.list(player, status)
    local list = {}
    local gates = Controller.gates(player)
    local rows = Registry.startable(player)
    if not gates then
        -- Lifestyle is missing, still loading, or its Wellness is off: say that once.
        local missing, wellness
        for _, row in ipairs(rows) do
            if row.entry.needs == "lifestyle" then
                if wellness == nil then wellness = row.reason end
            elseif row.ok then
                if offered(row.entry, status) then addEntry(list, player, status, row) end
            -- Cooking's own refusal (its setting, level 10) is not the missing-Lifestyle sentence.
            elseif not missing and row.entry.id ~= "cooking" then missing = row.reason end
        end
        local notice = wellness and missing and missing ~= wellness and (wellness .. " " .. missing) or wellness or missing
        return choresLast(list), Look.plain(notice)
    end
    for _, row in ipairs(rows) do
        local entry = row.entry
        if entry.kind ~= "job" and offered(entry, status) then addEntry(list, player, status, row, gates[entry.id]) end
    end
    local tiers, reachable = {}, {}
    for _, entry in ipairs(Registry.tierModes()) do
        local kind = entry.tierKind
        tiers[kind] = Jobs.tiers(player, status, kind)
        local best = tiers[kind][#tiers[kind]]
        if best then reachable[#reachable + 1] = best.label end
    end
    if #reachable > 0 then
        add(list, player, status, {id="tier", mode="recovery", title="Reach a moodle tier", tiers=tiers, menu=true,
            color=Theme.accent("tier"), icon=Look.defaultIcon,
            sub="Practise, then stop. Up to " .. table.concat(reachable, " or ")})
    end
    for _, row in ipairs(rows) do
        if row.entry.kind == "job" then addEntry(list, player, status, row) end
    end
    return choresLast(list)
end

-- Returns whether it started; the reason is shown where the player clicked.
function Jobs.launch(player, mode, tier, options)
    local started, message = Controller.launch(player, mode, Preferences.collectNearby(player), tier, options)
    local window = Handles.UI and Handles.UI.windows[player:getPlayerNum()]
    if not started and Handles.UI then window = Handles.UI.open(player) end
    if window then
        window.startError = not started and message or nil
        window:invalidate()
    end
    return started, message
end

function Jobs.stop(player, source)
    log:event("ui.stop", {"source", source}, player)
    Controller.stop(player, "You stopped Second Nature.", "player")
    local window = Handles.UI and Handles.UI.windows[player:getPlayerNum()]
    if window then window.startError = nil; window:invalidate() end
end

-- The tiers that can be reached, as UI/Menu entries grouped by practice: each the moodle's picture in its tier's tint
-- (Lifestyle has one picture, so the tint tells the tiers apart).
function Jobs.tierEntries(tiers)
    local function leaf(entry)
        local texture, tint = Tiers.texture(entry.kind, entry.tier)
        return {id = entry.mode .. "." .. entry.tier, label = entry.label, icon = texture, tint = texture and tint or nil,
            run = function(ctx) Jobs.launch(ctx.player, entry.mode, entry.tier) end}
    end
    local groups = {}
    for _, entry in ipairs(Registry.tierModes()) do
        if #(tiers[entry.tierKind] or {}) > 0 then groups[#groups + 1] = entry end
    end
    local out = {}
    for _, entry in ipairs(groups) do
        local leaves = {}
        for _, choice in ipairs(tiers[entry.tierKind]) do leaves[#leaves + 1] = leaf(choice) end
        if #groups > 1 then
            out[#out + 1] = {id = entry.id, label = entry.family, icon = Theme.icon(entry.icon), children = function() return leaves end}
        else
            for _, item in ipairs(leaves) do out[#out + 1] = item end
        end
    end
    return out
end

-- What a chore's `exposure` (where it leaves the survivor) is called when it gets a submenu of its own inside Chores:
-- the chores that stay put are the Chores list itself.
Jobs.exposures = {outdoor = "Outdoors", moving = "On the move"}

-- The game's skill category all of a registry entry's skills belong to (their perk parent): {id, label}, else nil
-- (a plan of mixed skills, a job with none, or perks the game does not list). Names are the game's, so they are translated.
local function category(entry)
    local shared
    for _, name in ipairs(entry.skills or {}) do
        local perk = Perks and Perks[name]
        if not perk then return nil end
        local info = Safe.read(function() return PerkFactory.getPerk(perk) end, nil) or perk
        local parent = Safe.read(function() return info:getParent() end, nil)
        local id = parent ~= nil and parent ~= Perks.None and Safe.read(function() return parent:getId() end, nil)
        if not id or shared and shared.id ~= tostring(id) then return nil end
        shared = shared or {id = tostring(id), label = Safe.read(function() return parent:getName() end, nil) or Look.skillName(tostring(id))}
    end
    return shared
end

-- The groups a job sits under, outermost first, from what its registry entry declares: a chore under Chores (and under
-- its exposure, when it leaves the survivor), a skill under its game category. None for the rest, which stay on top.
local function groupsOf(job)
    local entry = Registry.get(job.id)
    if not entry then return {} end
    if entry.kind == "chore" then
        return {{id = "chores", label = "Chores", icon = Look.menuIcon("chores"), keep = true},
            Jobs.exposures[entry.exposure] and {id = "chores." .. entry.exposure, label = Jobs.exposures[entry.exposure]} or nil}
    end
    local found = category(entry)
    return found and {{id = "category." .. found.id, label = found.label}} or {}
end

-- Leaves in order, each with its groups, as nested UI/Menu entries. In every list the jobs that sit in no group come first,
-- then the groups in the order of their first job. A group wears that job's icon unless it names one; a group left with one
-- entry is that entry (Chores stays a submenu: `keep`).
local function nest(leaves)
    local root = {items = {}, byId = {}}
    for _, leaf in ipairs(leaves) do
        local node = root
        for _, group in ipairs(leaf.groups) do
            local child = node.byId[group.id]
            if not child then
                child = {group = group, items = {}, byId = {}}
                node.byId[group.id], node.items[#node.items + 1] = child, child
            end
            node = child
        end
        node.items[#node.items + 1] = {entry = leaf.entry}
    end
    local function entries(node)
        local out = {}
        for _, item in ipairs(node.items) do
            if not item.group then out[#out + 1] = item.entry end
        end
        for _, item in ipairs(node.items) do
            if item.group then
                local inside = entries(item)
                if #inside == 1 and not item.group.keep then out[#out + 1] = inside[1]
                else
                    out[#out + 1] = {id = item.group.id, label = item.group.label, icon = item.group.icon or inside[1].icon,
                        children = function() return inside end}
                end
            end
        end
        return out
    end
    return entries(root)
end

-- Every job not running, as UI/Menu entries: each with its icon and what it does as its tooltip; one that cannot start now
-- is greyed with why (`disabled`). By default the list is flat in registry order, and opts.chores = "submenu" puts the
-- chores in one entry of their own at the end (the idle right-click menu). opts.grouped is the switching controls' list (the
-- running "Switch to" and the window's Switch): the jobs (Autopilot, a moodle tier) first, then the skills in the groups their
-- registry entries declare (see groupsOf), then Chores. opts.empty names the line shown when nothing else is listed;
-- opts.unavailable is a line of why some are missing (Jobs.list's second answer).
function Jobs.entries(player, status, opts)
    opts = opts or {}
    local jobs, unavailable = Jobs.list(player, status)
    local out, chores = {}, {}
    local function entry(job)
        if job.id == "tier" then
            return {id = "tier", label = job.title, icon = Look.menuIcon("tier"), children = function() return Jobs.tierEntries(job.tiers) end}
        end
        return {id = job.id, label = job.title, icon = Theme.icon(job.icon), tooltip = job.sub,
            disabled = job.disabled and (job.reason or "Cannot start now") or nil,
            run = function(ctx)
                log:event("ui.choose", {"job", job.id, "source", "menu"}, ctx.player)
                Jobs.launch(ctx.player, job.mode)
            end}
    end
    local first, rest = {}, {}
    for _, job in ipairs(jobs) do
        if not job.running then
            if opts.grouped then
                local declared = Registry.get(job.id)
                local into = (job.id == "tier" or declared and declared.kind == "job") and first or rest
                into[#into + 1] = {entry = entry(job), groups = groupsOf(job)}
            elseif job.chore and opts.chores == "submenu" then chores[#chores + 1] = entry(job)
            else out[#out + 1] = entry(job) end
        end
    end
    if opts.grouped then
        for _, leaf in ipairs(rest) do first[#first + 1] = leaf end
        out = nest(first)
    elseif #chores > 0 then
        out[#out + 1] = {id = "chores", label = "Chores", icon = Look.menuIcon("chores"), children = function() return chores end}
    end
    if unavailable and opts.unavailable ~= false then out[#out + 1] = {id = "unavailable", label = unavailable, icon = "info", disabled = true} end
    if #out == 0 and opts.empty then out[#out + 1] = {id = "empty", label = opts.empty, icon = "info", disabled = true} end
    return out
end

return Jobs
