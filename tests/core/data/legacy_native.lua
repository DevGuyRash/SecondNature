-- Data/Legacy on the game's real file API (getFileWriter, getFileReader) in an isolated cache folder: former Autopilot files,
-- written by the former code's own writers through the real writer, carried to the new files by the production Legacy,
-- Store, State and Owner. Run by tools/NativeStoreCheck.java.
local function check(condition, message) if not condition then error(message, 2) end end
local function eq(actual, expected, message)
    if actual ~= expected then error(message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2) end
end
local F = loadTest("core/data/former.lua")

getActivatedMods = function() return { contains = function() return false end } end
getWorld = function() return { getWorld = function() return "Native" end } end
isClient = function() return false end
local modData = { SecondNature = { world = "5" } }
ModData = { getOrCreate = function(name) modData[name] = modData[name] or {} return modData[name] end }
getCore = function() return { getGameMode = function() return "Sandbox" end } end
getServerOptions = function() return { getOptionByName = function() return nil end } end
getGameTime = function() return { getWorldAgeHours = function() return 1 end } end
local function survivor(forename, number, data)
    data = data or {}
    return { getUsername = function() return "" end, getModData = function() return data end, data = data,
        getPlayerNum = function() return number end,
        getDescriptor = function() return { getForename = function() return forename end, getSurname = function() return "Doe" end } end }
end

local Legacy = require "SecondNature/Core/Data/Legacy"
local Store = require "SecondNature/Core/Data/Store"
local State = require "SecondNature/Core/Data/State"
local Owner = require "SecondNature/Core/Data/Owner"
State.declare("autopilot", "Receipt")
State.declare("autopilot", "Kitchen")

F.writeRejoin("AutoMindful/rejoin.txt", { ip = "10.0.0.1", port = "16261", user = "ann", tries = "3" })
F.writeGeometry("AutoMindful/window-0.txt", { x = 10, y = 20, width = 500, height = 600, mini = false })
F.writeHud("AutoMindful/hud-0.txt", { bodyOpacity = 0.25, showHud = false })
F.writeIdle("AutoMindful/idle-training.txt", { reloading = 4 })
local ann = survivor("Ann", 0)
F.writeSaved("AutoMindful/saved.txt", { [F.ownerOf(ann)] = { AutoMindfulReceipt = { v = 2, text = 'q"\n\\' }, AutoMindfulKitchen = "plan" } })
F.writeOpened("AutoMindful/opened.txt", F.ownerOf(ann), { doors = { { key = "1:1|2:1|0", ax = 1, ay = 1, bx = 2, by = 1, z = 0, hx = 1, hy = 1, hours = 2, tag = "t" } }, cars = {} }, 1)

check(Legacy.machine(), "machine files carried")
eq(Store.load("autopilot/rejoin").tries, "3", "rejoin")
eq(Store.load("autopilot/window-0").width, 500, "window")
eq(Store.load("autopilot/hud-0").bodyOpacity, 0.25, "hud number")
eq(Store.load("autopilot/hud-0").showHud, false, "hud boolean")
eq(Store.load("autopilot/idle-training").reloading, 4, "idle goals")
check(Legacy.character(ann), "the survivor's data carried")
eq(Store.load("sp-Native-5/state")["-Ann-Doe-0"].Receipt.text, 'q"\n\\', "saved values, text whole")
eq(Store.load("sp-Native-5/state")["-Ann-Doe-0"].Kitchen, "plan", "kitchen")
eq(Store.load("autopilot/sp-Native-5/-Ann-Doe-0/opened").doors[1].tag, "t", "the opened-door ledger")
eq(Store.load("legacy")["file:autopilot.rejoin"], true, "recorded")
print("NATIVE LEGACY ok")
