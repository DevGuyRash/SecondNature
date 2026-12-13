-- Defense's settings: the schema for the core settings page (Core/Data/Settings, page `SecondNature`, option ids
-- `defense.<id>`; Feature.lua hands the schema over) and `Options.values()`, the
-- per-think read every Defense file uses, through the settings service (`Settings.get`; `Options.override` is the lab's way
-- to set one for the session). Nothing runs at load.
local Settings = require "SecondNature/Core/Data/Settings"
local Trigger = require "SecondNature/Defense/Trigger"
local Combat = require "SecondNature/Defense/Combat"

local Options = {}

local PREFIX = "defense."
local schema = {}
Options.schema = schema
Options.about = "Defense keeps the survivor unbitten. It steps in when you are away, busy or asleep and zombies close in, or on the key below, and keeps control until you take it back on purpose."

Options.AUTO_LEVELS = Trigger.LEVELS
Options.COMBAT_LEVELS = Combat.LEVELS
Options.LOG_LEVELS = { "off", "normal", "detailed" }

local function tick(id, label, default, tooltip)
    schema[#schema + 1] = { id = id, kind = "tick", default = default, label = label, tooltip = tooltip }
end
local function slider(id, label, min, max, step, default, tooltip)
    schema[#schema + 1] = { id = id, kind = "slider", default = default, range = { min, max, step }, label = label, tooltip = tooltip }
end
local function combo(id, label, default, choices, tooltip)
    schema[#schema + 1] = { id = id, kind = "combo", default = default, choices = choices, label = label, tooltip = tooltip }
end

-- (The options screen shows no help for combo boxes or sliders: what a player needs to know goes in the label. No percent
-- sign in any text: the game's translator takes it for a placeholder.)
schema[#schema + 1] = { id = "toggleKey", kind = "key", default = (Keyboard and Keyboard.KEY_INSERT) or 210,
    label = "Take control / give control back",
    tooltip = "Press once to let Defense take over right now. Press again to take control back." }
combo("autoLevel", "Automatic takeover", "Busy/sitting/idle", Options.AUTO_LEVELS,
    "When Defense may take control without being asked: never, asleep or away, also when you stand still or sit while zombies close in (default), or any danger. It never takes over while you drive.")
combo("combatLevel", "Fight back", "Winnable fights", Options.COMBAT_LEVELS,
    "When Defense may fight instead of only running: never (it still shoves off a zombie about to bite), only when cornered, winnable fights (default: one at a time, never when a second could reach you mid-swing), or clear the area.")
tick("rest", "Sit down to recover endurance when safe", true,
    "With nothing close, Defense sits to recover endurance faster. If health keeps falling with an open wound, it checks for a bandage before sitting and while seated. It still gets up for a pursuer.")
combo("logLevel", "Defense log detail", "normal", Options.LOG_LEVELS,
    "Off writes nothing; normal writes control taken and given back; detailed adds one decision summary per plan and what it equipped, in Zomboid/Lua/SecondNature/log/defense.")
tick("swapWeapons", "Switch to a better or unbroken weapon", true,
    "When it is safe, Defense switches to the melee weapon you would fight best with, from your hotbar, inventory, bags, or the floor and containers next to you. Bare hands count too.")
tick("salvage", "Go back for a broken weapon's parts", true,
    "When a weapon breaks while Defense is fighting and its head, blade or other parts fall, it goes back for them once nothing is after you and the walk is safe, if you have room.")
tick("markDrops", "Mark where a broken weapon's parts fell", true,
    "Shows a ring on the ground where a broken weapon's parts fell, until they are picked up or you leave the area.")
tick("dropBroken", "Drop the handle a broken weapon leaves", false,
    "When a weapon breaks while Defense is fighting and leaves its handle, it drops the handle once it is safe. Off: the handle stays in your inventory.")
slider("holdRelease", "Hold movement to take control back (seconds, 0 = key only)", 0, 5, 0.25, 1.5,
    "Holding a movement key this long gives control back. Brief or accidental presses are ignored. 0 turns this off; use the key instead.")
tick("aimRelease", "Aiming gives control back", true, "Holding the aim button for a moment hands control back so you can fight.")
tick("fightTakeover", "Pull me out when overwhelmed in a fight", false,
    "While you fight, Defense only warns. With this on, it takes over if you are nearly surrounded and exhausted or swarmed.")
tick("assist", "Threat warnings while you play", true, "Show where pursuers are, what is behind you and the safest direction, without taking control.")
tick("hud", "Show the Defense status line", true, "A short status line at the top of the screen.")
tick("killHud", "Show the kill counter", true,
    "A small counter of the zombies you have killed, this session by default. Click it to flip through the past 30 minutes, day and week, this fight, your own lookback and all time; right-click for more, hover for all of them at once. Counting goes on while it is hidden.")
tick("killStreak", "Show the kill streak on the kill counter", false,
    "Adds your streak to the kill counter: kills in a row with no more than a minute between them. It starts over after a minute without a kill.")
tick("threatRing", "Show where zombies are around you", true,
    "Crescents at your feet: solid red for attacks, solid orange for chasing or closing in, yellow outlines for searches, violet dashes for noise. A chevron points to the nearest threat that way. Counts start at two, excluding faint grey (idle) or blue-grey (busy elsewhere) marks. Needs the status line.")
tick("allowSprint", "Allow sprinting", true, "Defense sprints only when walking or jogging cannot keep a safe gap.")
slider("minSprintEndurance", "Endurance reserve before sprinting (percent; below it, only to escape)", 0, 80, 5, 25,
    "Below this, Defense sprints only when jogging would let a zombie reach you within two seconds.")
tick("allowSneak", "Sneak when unseen", true, "Sneak past zombies that have not noticed you, when no pursuer is close enough for the slower pace to matter.")
tick("closeDoors", "Close and lock doors behind me", true, "Close doors between you and pursuers, and lock them from inside when hiding in a building.")
tick("climb", "Use sheet ropes and ladders", true,
    "Climb a sheet rope or ladder out of reach, or down one to get away, when the climb is fast enough and the fall risk low. Upstairs with enough rope it ties its own escape rope to a window.")
tick("throw", "Throw explosives I carry", true,
    "Throw a pipe bomb, or another explosive you carry that goes off by itself, where the zombies after you will be, only when that removes more of them than fighting or getting away would and never where the blast could reach you.")
tick("windows", "Use windows as exits", true, "Open, or if necessary break, a window to escape. Broken glass is cleared first when there is time.")
tick("glassEmergency", "Climb through broken glass in emergencies", true,
    "When a zombie is about to reach you, climb through a broken window without clearing the glass (risk of cuts).")
tick("organize", "Move loose items into my bags when over-encumbered", true,
    "When it is safe, move items you are not holding or wearing into worn bags to reduce encumbrance.")
slider("afkSeconds", "Count me as away after (seconds without input)", 15, 600, 15, 60,
    "After this long without a key press, a mouse click, a step or an aim you count as away from the keyboard. A mouse that only moves does not count as input here.")

local defaults = {}
for _, entry in ipairs(schema) do defaults[entry.id] = entry.default end
Options.defaults = defaults

-- The core page is built from Feature.lua's declaration at OnGameBoot; reading a setting before that (a test, a loader that
-- brings the mod in late) declares it the same way, once.
local declared
local function ready()
    if not declared then
        declared = true
        Settings.register({ { id = "defense", title = "Defense", about = Options.about, settings = schema } })
    end
end
local function raw(id)
    ready()
    local value = Settings.get(PREFIX .. id)
    if value == nil then value = defaults[id] end
    return value
end

-- A combo's position in force, 0-based (Never = 0), as the levels the decision code compares.
local function level(id, fallback)
    ready()
    local index = Settings.index(PREFIX .. id)
    return index and index - 1 or fallback
end

function Options.values()
    local v = {
        combatLevel = level("combatLevel", 2),
        autoLevel = level("autoLevel", 2),
        logLevel = raw("logLevel"),
        holdRelease = tonumber(raw("holdRelease")) or 1.5,
        minSprintEndurance = (tonumber(raw("minSprintEndurance")) or 25) / 100,
        afkSeconds = tonumber(raw("afkSeconds")) or 60,
        reclaimCooldown = 20, debug = Options.debug == true,
    }
    for _, id in ipairs({ "rest", "swapWeapons", "salvage", "markDrops", "dropBroken", "aimRelease", "fightTakeover", "assist",
        "hud", "threatRing", "allowSprint", "allowSneak", "closeDoors", "windows", "climb", "throw", "glassEmergency", "organize" }) do
        v[id] = raw(id) == true
    end
    return v
end

-- How long without input counts the player as away from the keyboard (the slider; Presence reads it through its config).
function Options.afkMs() return (tonumber(raw("afkSeconds")) or 60) * 1000 end

function Options.toggleKey() ready(); return Settings.key(PREFIX .. "toggleKey") end

-- The kill counter's two switches (read by Defense/KillHud; not part of `values`, which the planner reads: the counter never
-- reaches combat). `Options.set` is a player's own choice from the counter's menu, saved like one made on the page.
function Options.killHud() return raw("killHud") == true end
function Options.killStreak() return raw("killStreak") == true end
function Options.set(id, value) ready(); return Settings.set(PREFIX .. id, value) end

-- The log level as the core logger reads it: a name.
function Options.logLevel() return raw("logLevel") or "normal" end

-- A value for this session (the lab): the settings service's override. A level may be given as its number (0 = Never).
local LEVELS = { autoLevel = Options.AUTO_LEVELS, combatLevel = Options.COMBAT_LEVELS }
function Options.override(id, value)
    ready()
    if LEVELS[id] and type(value) == "number" then value = LEVELS[id][value + 1] end
    if id == "debug" then Options.debug = value == true; return true end
    return Settings.override(PREFIX .. id, value)
end

-- Every session value taken away (the lab's reset).
function Options.resetOverrides()
    ready()
    Options.debug = nil
    for _, entry in ipairs(schema) do Settings.override(PREFIX .. entry.id, nil) end
end

return Options
