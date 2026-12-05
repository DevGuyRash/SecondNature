-- Every vehicle model the running game defines, searchable though a model is in no place
-- (PRD DAT-03): the VehicleScripts of getScriptManager():getAllVehicleScripts(), the list
-- the game's own vehicle spawner and mechanics menus read. For each: the name players see,
-- its script ID (module.name, as a remembered vehicle keeps it: BaseVehicle:getScriptName())
-- and its module.
--
-- The name is the one ISVehicleMenu.getVehicleDisplayName gives a vehicle: the translation
-- of "IGUI_VehicleName" plus the script's car model name or, failing that, its name; a burnt
-- wreck is "burnt" plus the name of the car it was. A name the game has no translation for
-- is the script's name, not a made-up one.
--
-- Built a few scripts a step (a handful of Java calls each). One that cannot be read is
-- counted, not skipped silently: Models.failed says how many, and a search says that some
-- models may be missing.
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Work = require "SecondNature/Core/Runtime/Work"
local Models = { ready = false, failed = 0, list = {}, byFull = {} }

-- How many scripts a step reads.
Models.PER_STEP = 20

function Models.reset()
    Models.ready, Models.failed, Models.list, Models.byFull = false, 0, {}, {}
end

local function lower(s) return string.lower(tostring(s)) end

-- The text for a translation key, or nil when the game has none (getTextOrNull is the game's).
local function translated(key)
    local text = getTextOrNull and getTextOrNull(key)
    if text == nil or text == "" or text == key then return nil end
    return text
end

-- What a model is called to a player (see the head of this file).
function Models.displayName(name, carName)
    -- As ISVehicleMenu.getVehicleDisplayName (vanilla): the car model's name, and a burnt one is
    -- always "Burnt" + the unburnt car's name where there is one, else + that name.
    local shown = translated("IGUI_VehicleName" .. ((carName and carName ~= "") and carName or name)) or name
    if string.find(name, "Burnt", 1, true) then
        local unburnt = translated("IGUI_VehicleName" .. string.gsub(name, "Burnt", ""))
        if unburnt then shown = unburnt end
        local burnt = getText and getText("IGUI_VehicleNameBurntCar", shown)
        if burnt and burnt ~= "" and burnt ~= "IGUI_VehicleNameBurntCar" then shown = burnt end
    end
    return shown
end

-- The entry of one VehicleScript.
local function entry(script)
    local name = script:getName()
    local full = script:getFullName()
    local module = script:getModule()
    local moduleName = module and module:getName() or string.match(full, "^([^.]+)%.")
    local shown = Models.displayName(name, script:getCarModelName())
    return { script = script, key = name, full = full, name = shown, lower = lower(shown), idList = { lower(full), lower(name) }, moduleName = moduleName or "", mod = lower(moduleName or ""),
        modList = { lower(moduleName or "") } }
end

-- `scripts` behaves like a Java ArrayList of VehicleScript (nil is an empty list). Returns a
-- step function that is true when done.
function Models.builder(scripts)
    -- Built aside and put in place in the last step: a search meanwhile sees the models as they
    -- were, never half of them (DAT-05).
    local list, byFull, failed = {}, {}, 0
    local i = 0
    return function()
        -- Up to Models.PER_STEP scripts, fewer when the step has had its time (Work.slice, every 4th).
        local over = Work.slice(4)
        for _ = 1, Models.PER_STEP do
            if not scripts or i >= scripts:size() then
                Models.list, Models.byFull, Models.failed, Models.ready = list, byFull, failed, true
                if failed > 0 then log:warn("models", { what = "vehicle models not all readable", failed = failed, read = #list }) end
                return true
            end
            local script = scripts:get(i)
            i = i + 1
            local ok, made = pcall(entry, script)
            if ok and made.name and made.name ~= "" then
                if not byFull[made.idList[1]] then
                    byFull[made.idList[1]] = made
                    list[#list + 1] = made
                end
            else
                failed = failed + 1
                if failed == 1 then log:warn("models", { what = "a vehicle script could not be read", why = tostring(made) }) end
            end
            if over() then return false end
        end
        return false
    end
end

-- The plain version for tests.
function Models.load(scripts)
    local step = Models.builder(scripts)
    while not step() do end
end

return Models
