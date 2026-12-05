-- Defense's settings schema (replaces the former options suite): the ids, texts that cannot break the
-- options screen, the defaults, and the session overrides.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local T = (loadTest and loadTest("defense/helper.lua")) or assert(loadfile("tests/defense/helper.lua"))()
local Options = require "SecondNature/Defense/Options"

local byId = {}
for _, entry in ipairs(Options.schema) do byId[entry.id] = entry end

T.case("the option ids are the names", function()
    for _, id in ipairs({ "toggleKey", "autoLevel", "combatLevel", "rest", "swapWeapons", "salvage", "markDrops", "dropBroken",
        "holdRelease", "aimRelease", "fightTakeover", "assist", "hud", "threatRing", "allowSprint", "minSprintEndurance",
        "allowSneak", "closeDoors", "climb", "throw", "windows", "glassEmergency", "organize", "afkSeconds" }) do
        T.truthy(byId[id], "option " .. id)
    end
    -- The decision log option became the module's log level.
    T.truthy(byId.logLevel and not byId.decisionLog, "logLevel replaces decisionLog")
    T.eq(byId.logLevel.kind, "combo", "a level")
    T.eq(byId.logLevel.default, "normal", "default level")
end)

T.case("no option text can break the options screen", function()
    -- The game's translator takes % for a format placeholder (and <br> for a line break).
    local seen = 0
    for _, entry in ipairs(Options.schema) do
        for _, text in ipairs({ entry.label or "", entry.tooltip or "" }) do
            seen = seen + 1
            T.truthy(not text:find("%", 1, true), entry.id .. " has a percent sign: " .. text)
            T.truthy(not text:lower():find("<br>", 1, true), entry.id .. " has a line break tag")
        end
    end
    T.truthy(seen > 40, "texts seen: " .. seen)
    T.truthy(not Options.about:find("%", 1, true), "about")
end)

T.case("combo items fit the closed combo box", function()
    -- About 150 px at the default font: roughly 18 characters.
    for _, entry in ipairs(Options.schema) do
        if entry.kind == "combo" then
            local found = false
            for _, name in ipairs(entry.choices) do
                T.truthy(#name <= 18, "too long: " .. name)
                found = found or name == entry.default
            end
            T.truthy(found, entry.id .. " default is one of its choices")
        end
    end
end)

T.case("defaults are the contract's values and the sliders stay in their ranges", function()
    local v = Options.values()
    T.eq(v.autoLevel, 2, "busy/sitting/idle")
    T.eq(v.combatLevel, 2, "winnable fights")
    T.eq(v.holdRelease, 1.5, "hold release")
    T.near(v.minSprintEndurance, 0.25, 1e-9, "sprint reserve")
    T.eq(v.afkSeconds, 60, "afk")
    T.eq(v.dropBroken, false, "off by default")
    T.eq(v.fightTakeover, false, "off by default")
    T.eq(v.rest, true, "on by default")
    T.eq(v.reclaimCooldown, 20, "cooldown")
    for _, entry in ipairs(Options.schema) do
        if entry.kind == "slider" then
            T.truthy(entry.default >= entry.range[1] and entry.default <= entry.range[2], entry.id .. " default in range")
        end
    end
end)

T.case("an override wins for the session and can be taken away", function()
    Options.override("rest", false)
    Options.override("combatLevel", 3)
    local v = Options.values()
    T.eq(v.rest, false, "override")
    T.eq(v.combatLevel, 3, "a level as a number")
    Options.resetOverrides()
    T.eq(Options.values().rest, true, "back to the default")
end)

print("PASS defense/options")
