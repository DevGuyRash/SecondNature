-- What Mechanics and generator repair assume of the installed game, read from its own files and run on its own code: the part
-- templates (time, skill, tools, what must be in place) against the numbers tests/autopilot/vehicle_game.lua holds, the installed
-- VehicleUtils.calculateInstallationSuccess against the chance worked out by hand, and then the scenarios of tests/autopilot/mechanics.lua
-- on the installed Vehicles.lua, ISVehiclePartMenu.lua and the install, uninstall, generator repair and generator switch timed
-- actions (loaded unchanged) instead of the transcriptions. Pass the game's media directory.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
next = nil
local media = assert(arg and arg[1], "Pass the installed game media directory")
SecondNatureStockMedia = media
local G = assert(loadfile("tests/autopilot/vehicle_game.lua"))()
local checks = 0
local function check(name, fn) fn(); checks = checks + 1; print("PASS " .. name) end

local function readFile(path)
    local file = assert(io.open(path, "rb"), path)
    local text = file:read("*a")
    file:close()
    return text
end

-- The text between a "{" at `from` and its closing "}".
local function braced(text, from)
    local open = text:find("{", from, true)
    local depth, at = 0, open
    repeat
        local c = text:sub(at, at)
        if c == "{" then depth = depth + 1 elseif c == "}" then depth = depth - 1 end
        at = at + 1
    until depth == 0
    return text:sub(open + 1, at - 2)
end

-- Every `table install` or `table uninstall` of a template: its lines at the top level (key = value), and the tools it lists.
local function tables(text, kind)
    local found, at = {}, 1
    while true do
        local s, e = text:find("table " .. kind .. "%s*\n", at)
        if not s then break end
        local body = braced(text, e)
        local scalars, tools, depth = {}, {}, 0
        for line in body:gmatch("[^\n]+") do
            if line:find("{", 1, true) then depth = depth + 1
            elseif line:find("}", 1, true) then depth = depth - 1
            else
                local key, value = line:match("^%s*([%w]+) = ([^,]+),?%s*$")
                if key and depth == 0 then scalars[key] = value end
                if key == "type" or key == "tags" then tools[#tools + 1] = key .. "=" .. value end
                if key == "equip" then tools[#tools] = tools[#tools] .. ";equip=" .. value end
            end
        end
        table.sort(tools)
        found[#found + 1] = {scalars = scalars, tools = tools}
        at = e + 1
    end
    return found
end

local files = {TireFrontLeft = "template_tire", BrakeFrontLeft = "template_brake", SuspensionFrontLeft = "template_suspension",
    Battery = "template_battery", EngineDoor = "template_engine_door", GasTank = "template_gastank", Muffler = "template_muffler",
    DoorFrontLeft = "template_door", HeadlightLeft = "template_headlight"}

check("each part of the test car is as its installed template has it: time, skill, recipe, what must be in place, tools, key", function()
    for _, id in ipairs(G.order) do
        local def = G.parts[id]
        local text = readFile(media .. "/scripts/generated/vehicles/" .. files[id] .. ".txt")
        for _, kind in ipairs({"install", "uninstall"}) do
            local expected = def[kind]
            local matched
            for _, block in ipairs(tables(text, kind)) do
                local same = true
                for key, value in pairs(expected) do
                    if key ~= "items" and block.scalars[key] ~= tostring(value) then same = false end
                end
                -- A part's own table may hold only what is particular to it (the wheel's requireInstalled): the wildcard part holds the rest.
                if same then matched = block end
            end
            if not matched then
                -- The scalars may be split between a specific part and the wildcard: each must be in some block of the kind.
                for key, value in pairs(expected) do
                    if key ~= "items" then
                        local any
                        for _, block in ipairs(tables(text, kind)) do if block.scalars[key] == tostring(value) then any = true end end
                        assert(any, id .. " " .. kind .. " " .. key .. " = " .. tostring(value))
                    end
                end
            end
            local want = {}
            for _, row in pairs(expected.items) do
                want[#want + 1] = (row.type and ("type=" .. row.type) or ("tags=" .. row.tags)) .. (row.equip and (";equip=" .. row.equip) or "")
            end
            table.sort(want)
            local have
            for _, block in ipairs(tables(text, kind)) do
                if #block.tools > 0 then have = block.tools end
            end
            assert(have and table.concat(have, ",") == table.concat(want, ","), id .. " " .. kind .. " tools: " .. table.concat(have or {}, ",") .. " vs " .. table.concat(want, ","))
        end
        assert((text:find("mechanicRequireKey = true", 1, true) ~= nil) == (def.key == true), id .. " key")
        assert((text:find("repairMechanic = true", 1, true) ~= nil) == (def.repair == true), id .. " repairMechanic")
    end
end)

check("the hood's fixes in the doubles are the installed vehiclesfixing.txt's, in its order", function()
    local text = readFile(media .. "/scripts/generated/vehicles/vehiclesfixing.txt")
    local found = {}
    for name, body in text:gmatch("fixing ([^\n{]-)%s*\n%s*(%b{})") do
        if body:find("Base.EngineDoor2", 1, true) then found[#found + 1] = {name = name, body = body} end
    end
    assert(#found == #G.hoodFixes, "hood fixes: " .. #found)
    for index, spec in ipairs(G.hoodFixes) do
        local body = found[index].body
        assert(found[index].name == spec.name, found[index].name)
        assert(body:find("GlobalItem = Base." .. spec.global.name .. "=" .. spec.global.uses, 1, true), spec.name .. " global")
        assert(tonumber(body:match("ConditionModifier = ([%d%.]+)")) == spec.modifier, spec.name .. " modifier")
        local rows = {}
        for line in body:gmatch("Fixer = ([^\n]+)") do rows[#rows + 1] = line:gsub(",%s*$", "") end
        assert(#rows == #spec.fixers, spec.name .. " fixers")
        for at, fixer in ipairs(spec.fixers) do
            local skills = {}
            for _, pair in ipairs(fixer.skills) do skills[#skills + 1] = pair[1] .. "=" .. pair[2] end
            local want = "Base." .. fixer.name .. (fixer.uses > 1 and ("=" .. fixer.uses) or "") .. "; " .. table.concat(skills, ";")
            assert(rows[at] == want, rows[at] .. " vs " .. want)
        end
    end
end)

-- The game's own scenarios, on the installed rules (mechanics.lua loads Vehicles.lua and the actions from `media`).
assert(loadfile("tests/autopilot/mechanics.lua"))()

check("the installed VehicleUtils.calculateInstallationSuccess gives the chance worked out by hand, for every required level at every survivor level", function()
    assert(VehicleUtils.callLua and VehicleUtils.calculateInstallationSuccess, "the installed Vehicles.lua is loaded")
    for required = 1, 7 do
        for level = 0, 10 do
            local chr = {getPerkLevel = function() return level end}
            local success, failure = VehicleUtils.calculateInstallationSuccess("Mechanics:" .. required, chr)
            assert(success == G.chance(required, level), "Mechanics:" .. required .. " at " .. level .. ": " .. success)
            assert(success + failure == 100, "the failure is the rest")
        end
    end
    assert(VehicleUtils.calculateInstallationSuccess(nil, {}) == 100 and VehicleUtils.calculateInstallationSuccess("", {}) == 100, "a part with no skill never fails")
end)

check("the installed uninstall action takes the script's time less a fifteenth for each level", function()
    local p = {getPerkLevel = function() return 3 end, isMechanicsCheat = function() return false end, isTimedActionInstant = function() return false end}
    local part = {getId = function() return "Tyre" end, getVehicle = function() return nil end, getInventoryItem = function() return nil end}
    local action = ISUninstallVehiclePart:new(p, part, 400)
    assert(action.maxTime == G.ticks(400, 3) and action.maxTime == 320, "400 ticks at level 3: " .. tostring(action.maxTime))
end)

print("PASS " .. checks .. " stock mechanics cases")
