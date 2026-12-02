-- Everything Second Nature can do, declared once. Each surface (the Start
-- list, both menus, the Now tab, the strip, the completion card, the Log
-- tab's wording, the progress snapshot) reads an entry from here instead of
-- keeping its own table of jobs. A declaration is plain data plus a few
-- functions, in Activities/<Name>.lua; see the field list below.
local Progress = require "AutoMindful/Progress"
local Theme = require "AutoMindful/Theme"

local Registry = {}
local entries, order = {}, {}
Registry.defaultIcon = "Mindful"

local kinds = {job=true, training=true, chore=true}

local function text(value) return type(value) == "string" and value ~= "" end
local function flag(value) return type(value) == "boolean" end
local function func(value) return type(value) == "function" end
local function names(value)
    if type(value) ~= "table" or #value == 0 then return false end
    for _, name in ipairs(value) do if not text(name) then return false end end
    return true
end
local function labels(value)
    if type(value) ~= "table" then return false end
    for code, label in pairs(value) do if not text(code) or not text(label) then return false end end
    return true
end
local function colour(value)
    return type(value) == "table" and type(value.r) == "number" and type(value.g) == "number" and type(value.b) == "number"
end

-- Every field a declaration may carry, and what a good value looks like.
--   id, kind          required; kind is job, training or chore
--   title             what the player reads (or skills, for the game's name)
--   sessionTitle      the completion card and switch notices, when not the title
--   skills            perk ids it trains, in the order a card lists them
--   color, icon       accent colour (r, g, b) and icon name; iconStock is the
--                     game texture used when the shipped icon is not mounted
--   summary           the Start row's second line, when describe is absent
--   describe          function(player, status) -> {sub, subSpans, tone, fraction}
--   offer             function(status) -> whether the Start list shows it now
--   listed            false keeps it out of the Start list
--   idle              true: an Autopilot idle step, not a job the Controller starts
--   needs             "lifestyle": cannot be listed without Lifestyle
--   readsFirst        its Lifestyle gate waits for reading when bored
--   work              its id is a phase of practice, driven by a native action
--   practiceClass     the native action class a work phase queues
--   phases            Log tab wording for the codes it produces
--   tierKind          a goal job that practises until a moodle tier (its skill id)
--   family            the moodle family a tier job reaches ("Mindfulness")
--   cardXP            false: its completion card lists no per-skill XP
--   progress          function(player) -> XP sample, when the perk is not enough
--   progressKind      function(status) -> the entry whose bar the strip shows
--   practising        function(status) -> whether it is training right now
local fields = {id=text, kind=function(v) return kinds[v] == true end, title=text, sessionTitle=text, skills=names,
    color=colour, icon=text, iconStock=text, summary=text, describe=func, offer=func, listed=flag, idle=flag, needs=text,
    readsFirst=flag, work=flag, practiceClass=text, phases=labels, tierKind=text, family=text, cardXP=flag,
    progress=func, progressKind=func, practising=func}

-- A rejected entry is logged and skipped; nothing here throws.
local function reject(id, problem)
    pcall(function()
        require("AutoMindful/Log").event(nil, "registry.rejected", "id", id, "problem", problem)
    end)
    return false
end

-- Adds an entry. Returns whether it was accepted.
function Registry.define(entry)
    if type(entry) ~= "table" then return reject(nil, "not a table") end
    local id = entry.id
    if not text(id) then return reject(nil, "missing id") end
    if entries[id] then return reject(id, "already defined") end
    for key, value in pairs(entry) do
        if type(key) ~= "string" or not fields[key] then return reject(id, "unknown field " .. tostring(key)) end
        if not fields[key](value) then return reject(id, "bad value for " .. key) end
    end
    if not entry.kind then return reject(id, "missing kind") end
    if not entry.title and not entry.skills then return reject(id, "needs a title or skills") end
    local stored = {}
    for key, value in pairs(entry) do stored[key] = value end
    stored.title = stored.title or Theme.skillName(stored.skills[1])
    stored.icon = stored.icon or Registry.defaultIcon
    if stored.listed == nil then stored.listed = not stored.idle end
    if stored.iconStock then Theme.stock[stored.icon] = stored.iconStock end
    entries[id] = stored
    order[#order + 1] = stored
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

-- A mode the Controller can start (an idle step is not one).
function Registry.isMode(id)
    local entry = Registry.get(id)
    return entry ~= nil and not entry.idle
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
    return Theme.skillName(entry.skills and entry.skills[1] or entry.title)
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

-- Log tab wording for a phase or decision code any entry produces.
function Registry.phaseLabel(code)
    if type(code) ~= "string" then return nil end
    for _, entry in ipairs(order) do
        local label = entry.phases and entry.phases[code]
        if label then return label end
    end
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
    for _, owner in ipairs(Registry.skillsOf(status.mode)) do
        if owner == entry then return true end
    end
    return false
end

-- The entry whose XP bar the strip draws for this status, if any.
function Registry.progressKind(status)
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
    return require("AutoMindful/Controller").check(player, id, tier)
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
for _, name in ipairs({"Yoga", "Meditation", "TrainBoth", "MeditationTier", "YogaTier", "Autopilot", "FirstAid", "Cooking"}) do
    Registry.define(require("AutoMindful/Activities/" .. name))
end

return Registry
