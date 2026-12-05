-- Every option of the former Autopilot page (AutoMindful) carries over to the Second Nature page with the same value: the
-- former page is built by the former code (tests/former/AutoMindfulOptions.lua), every option set to something other than its
-- default and saved by the game's own Mod Options code; then Data/Legacy migrates what the snapshot holds into the page
-- Autopilot declares now. Expected values are what the former page held, read from the former page itself.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local P = S.load("core/data/pzapi.lua")
local eq, check = S.eq, S.check
-- The game's own save, as it is before Settings.register guards it (the lines of pages it does not know run together).
local function gameSave()
    local Hooks = require "SecondNature/Core/Runtime/Hooks"
    local original = Hooks.original(PZAPI.ModOptions, "save")
    original(PZAPI.ModOptions)
end
local game = S.game()
P.install(game)
function getText(text) return text end
function getModInfoByID() return nil end

local world = { data = { SecondNature = { world = "1" } } }
function getWorld() return { getWorld = function() return "Save" end } end
function isClient() return false end
ModData = { getOrCreate = function(name) world.data[name] = world.data[name] or {} return world.data[name] end }
function getServerOptions() return { getOptionByName = function() return nil end } end
function getGameTime() return { getWorldAgeHours = function() return 1 end } end
function getActivatedMods() return { contains = function() return false end } end

-- 1. A player's file: the former page at non-default values --------------------------------------------------------------
S.load("former/AutoMindfulOptions.lua")
local former = PZAPI.ModOptions:getOptions("AutoMindful")
check(former, "the former page exists")
local expected, count = {}, 0
for index, option in ipairs(former.data) do
    if option.getValue and option.id then
        count = count + 1
        if option.type == "tickbox" then
            option:setValue(not option:getValue())
            expected[option.id] = { type = "tick", value = option:getValue() }
        elseif option.type == "slider" then
            local was = option:getValue()
            option:setValue(was + option.step <= option.max and was + option.step or was - option.step)
            expected[option.id] = { type = "slider", value = option:getValue() }
        elseif option.type == "keybind" then
            option:setValue(50 + count)
            expected[option.id] = { type = "key", value = 50 + count }
        elseif option.type == "combobox" then
            local was = option:getValue()
            option:setValue(was == #option.values and 1 or #option.values)
            expected[option.id] = { type = "combo", label = option.values[option:getValue()], position = option:getValue(), count = #option.values }
        end
    end
end
check(count >= 60, "the former page has all its options: " .. count)
PZAPI.ModOptions:save()
local file = game.files["ModOptions.ini"]
-- Another mod's page is in the file too, as the game keeps it.
file = file .. "tickbox|OtherMod|x|true\r\n"
game.files["ModOptions.ini"] = file

-- 2. The merged mod starts: the snapshot is taken first, then the game's own save runs the unknown lines together ------------
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
for _, name in ipairs({ "Runtime/Clock", "Runtime/Log", "Runtime/Hooks", "Runtime/Work", "Data/Store", "Data/Owner", "Data/State",
        "Data/Settings", "Data/Legacy" }) do S.fresh("SecondNature/Core/" .. name) end
for name in pairs(package.loaded) do
    if name:sub(1, 22) == "SecondNature/Autopilot" then package.loaded[name] = nil end
end
local Legacy = require "SecondNature/Core/Data/Legacy"
local Settings = require "SecondNature/Core/Data/Settings"
local Feature = require "SecondNature/Autopilot/Feature"
Legacy.snapshot()
Settings.register({ Feature })
PZAPI.ModOptions:load()
gameSave()   -- the options screen saves: the former lines are glued now
check(game.files["ModOptions.ini"]:find("[%w]combobox|AutoMindful|"), "(the game's own save ran the former lines together)")

-- 3. A world starts ----------------------------------------------------------------------------------------------------------
check(Legacy.settings(), "migrated")
local Options = require "SecondNature/Autopilot/Options"
local checked = 0
for id, want in pairs(expected) do
    local full = "autopilot." .. id
    local got = Settings.get(full)
    if want.type == "combo" then
        local label
        for _, choice in ipairs(Settings.choices(full)) do if choice.name == got then label = choice.label end end
        -- (Mechanics' choices show "50 percent" in Mod Options and "50%" in the window: the new choice is the same one.)
        local text = label
        for _, choice in ipairs(Settings.choices(full)) do if choice.name == got then text = choice.text or choice.label end end
        check(label == want.label or text == want.label, id .. ": the former choice " .. tostring(want.label) .. " is now " .. tostring(label))
        eq(Settings.index(full), want.position, id .. ": and it is in the same place in the list")
    elseif want.type == "key" then
        eq(Settings.key(full), want.value, id .. " key")
    else
        eq(got, want.value, id)
    end
    checked = checked + 1
end
check(checked == count, "every former option was checked: " .. checked .. " of " .. count)
-- The module reads them through its own accessors.
eq(Options.searchRadius(), expected.searchRadius.value, "Autopilot reads the migrated radius")
eq(Options.hudKey(), expected.hudKey.value, "and the hud key")
S.pass("legacy autopilot options: " .. count .. " options carried over")
