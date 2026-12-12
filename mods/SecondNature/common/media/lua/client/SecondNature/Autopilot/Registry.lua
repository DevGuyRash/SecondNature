-- Everything Second Nature can do, declared once. Each surface (the Start
-- list, both menus, the Now tab, the strip, the completion card, the Log
-- tab's wording, the progress snapshot) reads an entry from here instead of
-- keeping its own table of jobs. A declaration is plain data plus a few
-- functions, in Activities/<Name>.lua; see the field list below.
local Num = require "SecondNature/Core/Lang/Num"
local Progress = require "SecondNature/Autopilot/Progress"
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"

local Registry = {}
local entries, order = {}, {}
-- Every refusal, newest last: {id, problem}. Kept even when logging is off.
Registry.rejected = {}
-- Phase codes the Log tab already words. Read from their own leaf module when this
-- one loads, so a built-in declaration is held to them too and a reload of this
-- module alone keeps them.
local reserved = {}
-- True while the built-in declarations load; only they may declare dispatch.
local loading = true
-- The entries the Controller itself dispatches. Private: an entry's own table can be
-- edited by anyone holding it, so what it says about dispatch never decides anything.
local dispatching = {}
-- The entries the plan runs (they declared methods and no run), private for the same reason.
local planned = {}

local kinds = {job=true, training=true, chore=true}
local exposures = {still=true, moving=true, outdoor=true}

-- Declarations are untrusted input: everything below reads them raw (pairs and
-- rawget never run a metamethod), so a hostile table is refused, not thrown.
local function text(value) return type(value) == "string" and value ~= "" end
local function flag(value) return type(value) == "boolean" end
local function func(value) return type(value) == "function" end
local function number(value) return Num.finite(value, 0, math.huge) and value > 0 end
-- A proper list: keys 1..n with nothing missing, every element passing check.
local function list(check)
    return function(value)
        if type(value) ~= "table" then return false end
        local count, top = 0, 0
        for key, item in pairs(value) do
            if type(key) ~= "number" or key < 1 or key ~= math.floor(key) or not check(item) then return false end
            count = count + 1
            if key > top then top = key end
        end
        return count > 0 and count == top
    end
end
local function labels(value)
    if type(value) ~= "table" then return false end
    for code, label in pairs(value) do if not text(code) or not text(label) then return false end end
    return true
end
-- r, g, b and a, each a real number from 0 to 1 (NaN fails v == v).
local function colour(value)
    if type(value) ~= "table" then return false end
    for _, part in ipairs({"r", "g", "b", "a"}) do
        local v = rawget(value, part)
        if not Num.finite(v, 0, 1) then return false end
    end
    return true
end
local function method(value) return type(value) == "table" and text(rawget(value, "id")) end

-- Every field a declaration may carry, and what a good value looks like.
--   id, kind          required; kind is job, training or chore ("tier" is reserved)
--   title             what the player reads (else from parent, else the skill's name)
--   parent            an earlier entry this one is a variant of: title, skills,
--                     needs, colour and icon come from it unless given here
--   sessionTitle      the completion card and switch notices, when not the title
--   skills            perk ids it trains, in the order a card lists them
--   color, icon       accent colour (r, g, b, a) and icon name (else the first
--                     skill's perk icon, else Look.defaultIcon); iconStock is
--                     the game texture used when the shipped icon is not mounted
--   summary           the Start row's second line, when describe is absent
--   describe          function(player, status) -> {sub, subSpans, tone, fraction}
--   offer             function(status) -> whether the Start list shows it now
--   listed            false keeps it out of the Start list
--   idle              true: an Autopilot idle step, not a job the Controller starts
--   run               how it runs: R1's adapters name the Controller's existing path
--   dispatch          "controller": the Controller itself dispatches this mode.
--                     Only the built-in entries may say so; until R2's runner calls
--                     run, an entry without it cannot be started
--   needs             "lifestyle": cannot be listed without Lifestyle
--   readsFirst        its Lifestyle gate waits for reading when bored
--   work              its id is a phase of practice, driven by a native action
--   practiceClass     the native action class a work phase queues (work needs it)
--   phases            Log tab wording for the codes it produces
--   gatePhase         the phases code of its Lifestyle gate, which carries native text
--   tierKind, family  a goal job that practises until a moodle tier of that
--                     skill entry, and the moodle family it reaches ("Zen")
--   cardXP            false: its completion card lists no per-skill XP
--   progress          function(player) -> XP sample, when the perk is not enough
--   progressKind      function(status) -> the entry whose bar the strip shows
--   practising        function(status) -> whether it is training right now
--   exposure          still | moving | outdoor (where it leaves the survivor)
--   unattended, restful, idleAtMax   flags the runner will schedule by
--   minTurnMs         shortest turn under take turns
--   wants, ready, capture, restore, menu   the runner's hooks (R2)
--   restoreAfter      true: what it changed goes back after each unit of work, not only at the end
--   walks             true: its work moves the survivor (and may aim it): the Controller does not take that for the player
--   roams             true: it works inside the plan's roaming circle and comes back to its origin (plan 4.9); exposure moving or outdoor
--   holds             function(player) -> reason: ends the work in progress (pain during a set)
--   recovers          function(player) -> true while its only wait is Endurance coming back (the plan rests meanwhile)
--   via               the native practice a plan entry is trained through: Nimble is only trained by Yoga
--   preset            function(player) -> the plan spec ("fitness,yoga|alternate") that starting this entry runs
--   admit             function(player) -> ok, reason: a blocker that makes starting it pointless now (a weight that stops XP)
--   remaining         function(ctx) -> how many things a chore still has to do; 0 ends it (a chore has no skill level to reach)
--   tally             function(count) -> a sentence for the completion card, from the units of work it did
--   need              function(ctx) -> a want id and the reason, when nothing carried will do
--   differences       function(receipt, live) -> sentences on how the restore ended against the start
--   liveState         function(ctx, receipt) -> the live state differences compares with
--   settleRestore     function(ctx, receipt, step): update the receipt from what a restore step did
--   methods, settings                      the runner's method list and options (R2)
local fields = {id=text, kind=function(v) return kinds[v] == true end, title=text, parent=text, sessionTitle=text,
    skills=list(text), color=colour, icon=text, iconStock=text, summary=text, describe=func, offer=func, listed=flag, idle=flag,
    run=func, dispatch=function(v) return v == "controller" end, needs=text, readsFirst=flag, work=flag, practiceClass=text, phases=labels, gatePhase=text, tierKind=text, family=text,
    cardXP=flag, progress=func, progressKind=func, practising=func,
    exposure=function(v) return exposures[v] == true end, unattended=flag, restful=flag, idleAtMax=flag, minTurnMs=number,
    wants=func, ready=func, admit=func, holds=func, recovers=func, via=text, preset=func, restoreAfter=flag, walks=flag, roams=flag, capture=func, restore=func, menu=func, methods=list(method),
    need=func, differences=func, liveState=func, settleRestore=func, remaining=func, tally=func,
    settings=function(v) return type(v) == "table" end}

-- A refused entry is recorded and printed plainly: nothing here can throw,
-- logging need not be on, and nothing depends on the clock or os.
local function reject(id, problem)
    local name = text(id) and id or "?"
    Registry.rejected[#Registry.rejected + 1] = {id=name, problem=problem}
    print("[SecondNature] registry: refused " .. name .. ": " .. problem)
    return false
end

-- The Log tab's words for a code, from any entry.
function Registry.phaseLabel(code)
    if type(code) ~= "string" then return nil end
    for _, entry in ipairs(order) do
        local label = entry.phases and rawget(entry.phases, code)
        if label then return label end
    end
end

-- Codes the Log tab words itself; no entry may reuse one.
function Registry.reserve(codes)
    for code in pairs(codes) do reserved[code] = true end
end

for code in pairs(require "SecondNature/Autopilot/DecisionCodes") do reserved[code] = true end

local function taken(code) return reserved[code] == true or Registry.phaseLabel(code) ~= nil end

local function check(e)
    local id = e.id
    if not text(id) then return "missing id" end
    if id == "tier" then return "id tier is reserved" end
    if entries[id] then return "already defined" end
    for key, value in pairs(e) do
        if type(key) ~= "string" then return "unknown field (not a name)" end
        if not fields[key] then return "unknown field " .. key end
        if not fields[key](value) then return "bad value for " .. key end
    end
    if not e.kind then return "missing kind" end
    local parent = e.parent and entries[e.parent]
    if e.parent and not parent then return "unknown parent " .. e.parent end
    if not e.title and not e.skills and not (parent and parent.title) then return "needs a title or skills" end
    if e.tierKind and not e.family then return "tierKind needs family" end
    if e.family and not e.tierKind then return "family needs tierKind" end
    if e.work and not e.practiceClass then return "work needs practiceClass" end
    if e.roams and e.exposure ~= "moving" and e.exposure ~= "outdoor" then return "roams needs exposure moving or outdoor" end
    if e.listed == true and e.idle == true then return "listed and idle together" end
    if e.dispatch and not loading then return "dispatch is reserved to the built-in entries" end
    if e.gatePhase and not (e.phases and rawget(e.phases, e.gatePhase)) then return "gatePhase is not one of its phases" end
    for code in pairs(e.phases or {}) do
        if taken(code) then return "phase code " .. code .. " is already worded" end
    end
    if e.work and taken(id) then return "work phase " .. id .. " is already worded" end
    return nil
end

-- A deep copy that refuses a table which contains itself (the walk would never end)
-- or is nested absurdly deep. path holds the tables being walked down, so a table
-- shared by two fields is fine and only a loop is refused.
local function copy(value, path, depth)
    if type(value) ~= "table" then return value end
    if path[value] then return nil, "has a table that contains itself" end
    if depth > 8 then return nil, "is nested too deeply" end
    path[value] = true
    local result = {}
    for key, item in pairs(value) do
        local kept, problem = copy(item, path, depth + 1)
        if problem then path[value] = nil; return nil, problem end
        result[key] = kept
    end
    path[value] = nil
    return result
end

-- Adds an entry. Returns whether it was accepted.
function Registry.define(entry)
    if type(entry) ~= "table" then return reject(nil, "not a table") end
    -- A metatable could run code when a field is missing; no declaration needs one.
    if getmetatable(entry) ~= nil then return reject(rawget(entry, "id"), "has a metatable") end
    -- Copied raw, nested tables too: nothing stored can run a metamethod later.
    local e = {}
    for key, value in pairs(entry) do
        local kept, problem = copy(value, {}, 1)
        if problem then return reject(rawget(entry, "id"), (type(key) == "string" and key or "a field") .. " " .. problem) end
        e[key] = kept
    end
    local problem = check(e)
    if problem then return reject(e.id, problem) end
    local parent = e.parent and entries[e.parent]
    if parent then
        for _, key in ipairs({"title", "skills", "needs", "color", "icon"}) do
            if e[key] == nil then e[key] = parent[key] end
        end
    end
    e.title = e.title or Look.skillName(e.skills[1])
    e.icon = e.icon or e.skills and e.skills[1] or Look.defaultIcon
    if e.iconStock then
        local existing = Theme.stock[e.icon]
        if existing and existing ~= e.iconStock then return reject(e.id, "iconStock would replace the texture of icon " .. e.icon) end
        Theme.stock[e.icon] = e.iconStock
    end
    if e.listed == nil then e.listed = not e.idle end
    entries[e.id] = e
    order[#order + 1] = e
    if e.dispatch == "controller" then dispatching[e.id] = true end
    if e.methods and not e.run and not e.idle then planned[e.id] = true end
    return true
end

function Registry.get(id)
    if type(id) ~= "string" then return nil end
    return entries[id]
end

-- Entries in the order they were declared, optionally of one kind.
function Registry.all(kind)
    local result = {}
    for _, entry in ipairs(order) do
        if not kind or entry.kind == kind then result[#result + 1] = entry end
    end
    return result
end

-- A mode the Controller can start: it declares how it runs (an idle step does not).
function Registry.isMode(id)
    local entry = Registry.get(id)
    return entry ~= nil and not entry.idle and entry.run ~= nil and dispatching[id] == true
end

-- An entry the plan can run: it declares methods (an adapter declares run instead).
function Registry.isPlanned(id)
    local entry = Registry.get(id)
    return entry ~= nil and planned[id] == true and entry.methods ~= nil
end

-- An entry a plan can hold: one the runner trains with (it declared methods), or a native practice
-- (Meditation, Yoga) that a plan runs as one session at a time. Starting such a practice by itself
-- stays the Controller's own job.
function Registry.isPlannable(id)
    local entry = Registry.get(id)
    if entry == nil then return false end
    if Registry.isPlanned(id) then return true end
    return entry.work == true and dispatching[id] == true and entry.skills ~= nil and not entry.tierKind
end

-- The plan spec a preset entry starts ("fitness,strength|alternate"), or nil for any other entry.
function Registry.preset(id, player)
    local entry = Registry.get(id)
    if not entry or not entry.preset then return nil end
    local ok, spec = pcall(entry.preset, player)
    return ok and type(spec) == "string" and spec ~= "" and spec or nil
end

-- A phase that is a plan entry putting things back: its id and "-restore" ("fitness-restore").
function Registry.isRestorePhase(phase)
    return type(phase) == "string" and phase:sub(-8) == "-restore" and Registry.isPlanned(phase:sub(1, -9))
end

function Registry.title(id)
    local entry = Registry.get(id)
    return entry and entry.title
end

function Registry.sessionTitle(id)
    local entry = Registry.get(id)
    return entry and (entry.sessionTitle or entry.title)
end

-- The skill's name as the game shows it, else the entry's own title.
function Registry.skillName(id)
    local entry = Registry.get(id)
    if not entry then return nil end
    return Look.skillName(entry.skills and entry.skills[1] or entry.title)
end

function Registry.color(id)
    local entry = Registry.get(id)
    return entry and entry.color
end

function Registry.icon(id)
    local entry = Registry.get(id)
    return entry and entry.icon
end

function Registry.practiceClass(id)
    local entry = Registry.get(id)
    return entry and entry.practiceClass
end

-- The entry that owns a perk by itself (not a pair such as Train Both, nor a tier goal).
function Registry.forPerk(perk)
    for _, entry in ipairs(order) do
        if entry.skills and #entry.skills == 1 and entry.skills[1] == perk and not entry.tierKind then return entry end
    end
end

-- The single-skill entries an entry trains, in its own order.
function Registry.skillsOf(id)
    local entry, result = Registry.get(id), {}
    for _, perk in ipairs(entry and entry.skills or {}) do
        local owner = Registry.forPerk(perk)
        if owner then result[#result + 1] = owner end
    end
    return result
end

-- The goal job that practises until a moodle tier of this skill, and the list of them.
function Registry.tierModes()
    local result = {}
    for _, entry in ipairs(order) do
        if entry.tierKind then result[#result + 1] = entry end
    end
    return result
end

function Registry.tierKind(id)
    local entry = Registry.get(id)
    return entry and entry.tierKind
end

function Registry.tierMode(kind)
    for _, entry in ipairs(Registry.tierModes()) do
        if entry.tierKind == kind then return entry end
    end
end

-- Whether a code is the Lifestyle gate of an entry, whose reason is native text.
function Registry.keepsNativeReason(code)
    if type(code) ~= "string" then return false end
    for _, entry in ipairs(order) do
        if entry.gatePhase == code then return true end
    end
    return false
end

-- The code a skill's Lifestyle gate is recorded under (nil when it has none).
function Registry.gatePhase(id)
    local entry = Registry.get(id)
    return entry and entry.gatePhase
end

-- Whether a phase is a native practice running (yoga, meditation).
function Registry.isWorkPhase(phase)
    local entry = Registry.get(phase)
    return entry ~= nil and entry.work == true
end

-- XP, level and what it needs for one entry: its own reader, else the game's perk.
function Registry.progress(player, entry)
    if entry.progress then return entry.progress(player) end
    -- Only the entry that owns a perk reads it (a tier goal shares its practice's).
    local owner = entry.skills and #entry.skills == 1 and Registry.forPerk(entry.skills[1]) == entry
    local perk = owner and Perks and Perks[entry.skills[1]]
    if perk then return Progress.perk(player, perk) end
end

-- Whether a status (Controller.status) shows this entry training right now.
function Registry.trained(status, entry)
    if entry.practising then return entry.practising(status) == true end
    -- A plan (Autopilot running chosen activities) trains the skills of its entries.
    for _, id in ipairs(status.plan and status.plan.ids or {}) do
        for _, owner in ipairs(Registry.skillsOf(id)) do
            if owner == entry then return true end
        end
    end
    for _, owner in ipairs(Registry.skillsOf(status.mode)) do
        if owner == entry then return true end
    end
    return false
end

-- The entry a status shows as the running job: the first activity of a plan (Autopilot
-- with chosen activities), else the mode itself.
function Registry.shown(status)
    return status.plan and status.plan.ids and status.plan.ids[1] or status.cooking and "cooking" or status.mode
end

-- The entry whose XP bar the strip draws for this status, if any.
function Registry.progressKind(status)
    local planned = status.plan and status.plan.ids and status.plan.ids[1]
    local owner = planned and Registry.skillsOf(planned)[1]
    if owner then return owner.id end
    if status.cooking then return "cooking" end
    local entry = Registry.get(status.mode)
    if not entry then return nil end
    local kind = entry.progressKind and entry.progressKind(status)
    if kind then return kind end
    local first = Registry.skillsOf(status.mode)[1]
    return first and first.id
end

-- Whether this survivor could start it now and why not, from the Controller.
function Registry.check(player, id, tier)
    -- Required here, not above: the Controller reads this registry when it loads.
    return require("SecondNature/Autopilot/Controller").check(player, id, tier)
end

-- Everything the Start list offers, each with the Controller's answer.
function Registry.startable(player)
    local rows = {}
    for _, entry in ipairs(order) do
        if entry.listed then
            local ok, reason = Registry.check(player, entry.id)
            rows[#rows + 1] = {entry=entry, ok=ok == true, reason=reason}
        end
    end
    return rows
end

-- Kahlua cannot list a directory, so every declaration is named here.
for _, name in ipairs({"Yoga", "Meditation", "TrainBoth", "MeditationTier", "YogaTier", "Autopilot", "FirstAid", "Cooking", "Reloading", "Fitness", "Strength", "Sprinting", "Nimble", "AimWalk", "BodyMind", "Tailoring",
        "Carving", "Knapping", "Masonry", "Carpentry", "Maintenance", "Electrical", "Butchering", "Metalworking", "Smithing", "Glassmaking", "Pottery", "Mechanics", "FirstAidPractice", "Inventing",
        "Mend", "Rip", "Open", "Repack", "Sterilise", "FillMagazines", "ReadMagazines", "Generator", "HaulLogs", "FishingNets", "TrapRounds", "TendCrops", "AnimalCare", "Wash", "Media", "Mining"}) do
    Registry.define(require("SecondNature/Autopilot/Activities/" .. name))
end
loading = false

return Registry
