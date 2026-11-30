-- Fuel for the rest of a route, gas stations along the way, and arriving before dark.
-- Every expected value is worked out by hand in the test (arithmetic written out), from the rules
-- the request and the game's code state, never read back from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] route_fuel_dusk
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near
local function has(text, piece, what)
    if type(text) ~= "string" or not string.find(text, piece, 1, true) then error((what or "text") .. ": " .. tostring(text) .. " lacks " .. piece, 2) end
end
local function lacks(text, piece, what)
    if type(text) == "string" and string.find(text, piece, 1, true) then error((what or "text") .. ": " .. tostring(text) .. " has " .. piece, 2) end
end
-- The translation as the tests read it: the key and its arguments.
local function say(key, ...) return key .. "(" .. table.concat({ ... }, ",") .. ")" end

T.quietLog()
local Fuel = require "KnoxAtlas/Fuel"
local Dusk = require "KnoxAtlas/Dusk"
local Gas = require "KnoxAtlas/Gas"
local Travel = require "KnoxAtlas/Travel"
local Route = require "KnoxAtlas/Route"
local World = require "KnoxAtlas/World"
local Vehicles = require "KnoxAtlas/Vehicles"

-- Fuel: what the route needs against the tank ----------------------------------------------------------
-- 1000 tiles at 0.002 a tile with a spread of 0.0005: the need is 2.0, between 1000 * (0.002 - 0.0005) = 1.5
-- and 1000 * (0.002 + 0.0005) = 2.5. A tank of 10 units is a full tank.
local base = { tiles = 1000, capacity = 10, n = 3, mean = 0.002, sd = 0.0005, min = 3, from = "context" }
local function assess(over)
    local input = {}
    for k, v in pairs(base) do input[k] = v end
    for k, v in pairs(over) do input[k] = v end
    return Fuel.assess(input)
end

test("with a range: short below the low end, unsure between the ends, enough above the high end", function()
    local a = assess({ tank = 1.2 })
    eq(a.state, "short") near(a.need.lo, 1.5) near(a.need.est, 2.0) near(a.need.hi, 2.5)
    eq(assess({ tank = 1.5 }).state, "unsure", "the low end itself is not short of it")
    eq(assess({ tank = 2.0 }).state, "unsure", "the estimate lies inside the range")
    eq(assess({ tank = 2.4 }).state, "unsure")
    eq(assess({ tank = 2.5 }).state, "fits", "as much as the high end")
    eq(assess({ tank = 9 }).state, "fits")
end)

test("the lowest the rate is taken at is a quarter of the mean: a wide spread cannot make the need nothing", function()
    -- mean 0.002, spread 0.003: mean - spread is negative, so the floor 0.002 * 0.25 = 0.0005 is used: 1000 * 0.0005 = 0.5.
    local a = assess({ sd = 0.003, tank = 0.4 })
    near(a.need.lo, 0.5) near(a.need.hi, 5.0) eq(a.state, "short", "0.4 is under the floor's need")
    eq(assess({ sd = 0.003, tank = 0.6 }).state, "unsure")
end)

test("without a range there is one estimate: a tank under it is unsure, never may-not-reach", function()
    local a = assess({ n = 2, sd = false, tank = 1.9 })
    eq(a.state, "unsure") eq(a.need.lo, nil) eq(a.need.hi, nil) near(a.need.est, 2.0)
    eq(assess({ n = 2, sd = false, tank = 2.0 }).state, "estimate", "enough for the estimate: no verdict is made from one figure")
    eq(assess({ n = 2, sd = false, tank = 0.1 }).state, "unsure", "a little fuel is under the estimate, but the estimate is not a range")
end)

test("an empty tank with road to go is short, with or without a range: nothing in the tank reaches any distance", function()
    -- Before, one estimate called a tank of nothing "unsure"; but a rate above nothing times a distance above
    -- nothing needs more than nothing, so no spread is needed to say it cannot reach.
    eq(assess({ n = 1, sd = false, tank = 0 }).state, "short")
    eq(assess({ tank = 0 }).state, "short")
    local l = Fuel.lines(assess({ n = 1, sd = false, tank = 0 }), say, tostring)
    eq(l.title, "fuelTitleShort()") eq(l.tone, "bad")
    eq(l.why[#l.why - 1], "fuelWhyEmpty()", "the reason is the empty tank, not a low end that was never made")
    eq(Fuel.hud(assess({ n = 1, sd = false, tank = 0 }), say), "fuelHudShort(20%,0%)", "the warning names the one estimate")
end)

test("unknown stays unknown: no rate, no tank, nothing left to go", function()
    eq(assess({ mean = false, n = 0, tank = 5 }).state, "unlearned")
    eq(assess({ mean = 0, n = 2, tank = 5 }).state, "unlearned", "a rate of nothing is not a rate")
    eq(assess({ tank = nil }).state, "noTank")
    eq(assess({ tiles = 0, tank = 5 }).state, "noRoute")
    eq(assess({ tiles = false, tank = 5 }).state, "noRoute")
end)

test("how far the tank goes is a range too: at the high rate, the mean and the low rate", function()
    -- Tank 2.0: 2.0 / 0.0025 = 800 tiles, 2.0 / 0.002 = 1000, 2.0 / 0.0015 = 1333.33.
    local a = assess({ tank = 2.0 })
    near(a.reach.lo, 800, 1e-9) near(a.reach.est, 1000, 1e-9) near(a.reach.hi, 2.0 / 0.0015, 1e-9)
    -- One estimate: one distance.
    local b = assess({ n = 2, sd = false, tank = 2.0 })
    eq(b.reach.lo, nil) near(b.reach.est, 1000, 1e-9)
end)

test("the words put the verdict first as the title, the need and the tank under it, as a range in shares of a full tank", function()
    local short = Fuel.lines(assess({ tank = 1.2 }), say, function(d) return d .. "t" end)
    -- 2.0 / 10 = 20%, 1.5 / 10 = 15%, 2.5 / 10 = 25%, tank 1.2 / 10 = 12%.
    eq(short.title, "fuelTitleShort()") eq(short.lines[1], "fuelRow(fuelNeedRange(20%,15%,25%),12%)") eq(#short.lines, 1)
    eq(short.tone, "bad")
    eq(short.why[1], "fuelWhyRoute(1000t)")
    local unsure = Fuel.lines(assess({ tank = 2.0 }), say, tostring)
    eq(unsure.title, "fuelTitleUnsure()") eq(unsure.lines[1], "fuelRow(fuelNeedRange(20%,15%,25%),20%)") eq(unsure.tone, "maybe")
    lacks(unsure.title, "Short", "a straddling range is not may-not-reach")
    local fits = Fuel.lines(assess({ tank = 3 }), say, tostring)
    eq(fits.title, "fuelTitleFits()") eq(fits.lines[1], "fuelRow(fuelNeedRange(20%,15%,25%),30%)") eq(fits.tone, nil)
    -- Without a capacity the game's units are said.
    local units = Fuel.lines(assess({ tank = 1.2, capacity = false }), say, tostring)
    has(units.lines[1], "fuelNeedRange(fuelUnits(2),fuelUnits(1.5),fuelUnits(2.5))")
end)

test("the explanation of the tank gives the share and then the game's units, not a share of a share", function()
    -- Tank 2.0 of 10: 20% of a full tank, and in units 2 of 10.
    local l = Fuel.lines(assess({ tank = 2.0 }), say, tostring)
    local found
    for _, line in ipairs(l.why) do if line:find("fuelWhyTank", 1, true) then found = line end end
    eq(found, "fuelWhyTank(20%,2,10)")
    found = nil
    for _, line in ipairs(Fuel.lines(assess({ tank = 2.0, capacity = false }), say, tostring).why) do if line:find("fuelWhyTank", 1, true) then found = line end end
    eq(found, "fuelWhyTank(fuelUnits(2),2,?)", "no capacity: the unknown is a question mark")
end)

test("the words for one estimate say how many drives it rests on and make no verdict of may-not-reach", function()
    local l = Fuel.lines(assess({ n = 2, sd = false, tank = 1.9 }), say, tostring)
    eq(l.title, "fuelTitleUnsure()")
    eq(l.lines[1], "fuelRow(fuelNeedAbout(20%),19%)") eq(l.lines[2], "fuelNoRange(2,3)")
    lacks(l.title, "Short")
    eq(l.tone, "maybe")
end)

test("no learned rate says so with the drives counted, and the tank; with a trailer it says that", function()
    local l = Fuel.lines(assess({ mean = false, n = 1, tank = 4 }), say, tostring)
    eq(l.title, "fuelTitleUnlearned()") eq(l.lines[1], "fuelUnlearned(1,3)") eq(l.lines[2], "fuelRowTank(40%)") eq(l.tone, nil)
    eq(Fuel.lines(assess({ mean = false, n = 0, tank = 4, towing = true }), say, tostring).lines[1], "fuelUnlearnedTow(0,3)")
    eq(Fuel.lines(assess({ tank = nil }), say, tostring).lines[1], "fuelNoTank()")
    eq(Fuel.lines(assess({ tiles = 0, tank = 4 }), say, tostring).title, nil)
end)

test("a rate learned without this load, or kept from an older version, is said as such", function()
    local other = Fuel.lines(assess({ tank = 3, other = true, from = "vehicle" }), say, tostring)
    eq(other.lines[#other.lines], "fuelOtherLoad()")
    -- An old figure has no count of drives behind it that is known: none is said, "no range yet (N of 3)" included.
    local legacy = Fuel.lines(assess({ tank = 3, n = false, sd = false, from = "legacy" }), say, tostring)
    eq(legacy.lines[#legacy.lines], "fuelLegacy()")
    for _, line in ipairs(legacy.lines) do lacks(line, "fuelNoRange") end
    for _, line in ipairs(legacy.why) do lacks(line, "fuelWhyOneEstimate") end
    has(table.concat(legacy.why, " "), "fuelWhyLegacy()")
    eq(#Fuel.lines(assess({ tank = 3 }), say, tostring).lines, 1)
end)

test("the warning above the hotbar only when it may not reach or is unsure", function()
    eq(Fuel.hud(assess({ tank = 1.2 }), say), "fuelHudShort(15%,12%)")
    eq(Fuel.hud(assess({ tank = 2.0 }), say), "fuelHudUnsure(20%)")
    eq(Fuel.hud(assess({ tank = 3 }), say), nil)
    eq(Fuel.hud(assess({ mean = false, n = 0, tank = 3 }), say), nil, "not learned is not a warning")
end)

-- The vehicle: the learned rate, the tank as the engine reports it ----------------------------------------
local clock = 0
function getTimestampMs() clock = clock + 20000 return clock end
local function fakeVehicle(script, fuel, capacity, trailer, load)
    local tank = { getContainerContentAmount = function() return fuel end, getContainerCapacity = function() return capacity end }
    local box = load and { getContentsWeight = function() return load end } or nil
    local part = { getItemContainer = function() return box end }
    local v = { getScriptName = function() return script end,
        getVehicleTowing = function() return trailer and { getScriptName = function() return trailer end } or nil end,
        getVehicleTowedBy = function() return nil end,
        getPartById = function(_, id) if id == "GasTank" then return tank end return nil end,
        getPartCount = function() return load and 1 or 0 end,
        getPartByIndex = function() return part end }
    return v
end
local function fakePlayer(v) return { getVehicle = function() return v end } end
local function learn(context, list) for _, per in ipairs(list) do Travel.addFuel(context, per) end end

test("a vehicle with three drives learned gets the range of the rest of the route against its tank", function()
    Travel.load({})
    -- Samples 0.0015, 0.002, 0.0025: mean 0.002; squared deviations 2.5e-7 + 0 + 2.5e-7 = 5e-7, over n - 1 = 2: 2.5e-7, spread 0.0005.
    learn("Car", { 0.0015, 0.002, 0.0025 })
    local a = Vehicles.assess(fakePlayer(fakeVehicle("Car", 2.0, 10)), 1000)
    eq(a.state, "unsure") near(a.need.lo, 1.5, 1e-9) near(a.need.hi, 2.5, 1e-9) eq(a.n, 3) eq(a.other, false)
    eq(Vehicles.assess(fakePlayer(fakeVehicle("Car", 1.0, 10)), 1000).state, "short")
    eq(Vehicles.assess(fakePlayer(fakeVehicle("Car", 4.0, 10)), 1000).state, "fits")
    eq(Vehicles.assess(nil, 1000), nil, "no player")
    eq(Vehicles.assess(fakePlayer(nil), 1000), nil, "not in a vehicle: nothing to say")
end)

test("a vehicle never learned is unlearned with its drives counted; another vehicle's rate is not used", function()
    Travel.load({})
    learn("Car", { 0.0015, 0.002, 0.0025 })
    local a = Vehicles.assess(fakePlayer(fakeVehicle("Van", 5, 10)), 1000)
    eq(a.state, "unlearned") eq(a.n, 0) eq(a.min, 3)
    learn("Van", { 0.004 })
    a = Vehicles.assess(fakePlayer(fakeVehicle("Van2", 5, 10)), 1000)
    eq(a.state, "unlearned")
end)

test("one drive learned is one estimate with no range", function()
    Travel.load({})
    learn("Bus", { 0.004 })
    local a = Vehicles.assess(fakePlayer(fakeVehicle("Bus", 3.0, 10)), 1000)
    -- 1000 * 0.004 = 4.0 needed, 3.0 held: under the one estimate, so unsure, with no range.
    eq(a.state, "unsure") eq(a.need.lo, nil) near(a.need.est, 4.0, 1e-9) eq(a.n, 1)
end)

test("a heavy load uses the vehicle's rate from lighter drives and says so; towing never borrows one", function()
    Travel.load({})
    learn("Pickup", { 0.0015, 0.002, 0.0025 })
    -- 150 kg in its containers is a heavy load (100 kg or more): its own context "Pickup|heavy" has no drives yet.
    local a = Vehicles.assess(fakePlayer(fakeVehicle("Pickup", 3, 10, nil, 150)), 1000)
    eq(a.state, "fits") eq(a.other, true) eq(a.from, "vehicle")
    -- Towing a trailer: the plain vehicle's rate does not stand in (towing costs more).
    local t = Vehicles.assess(fakePlayer(fakeVehicle("Pickup", 3, 10, "Trailer", nil)), 1000)
    eq(t.state, "unlearned") eq(t.towing, true) eq(t.n, 0)
    -- Once the towing context has one drive, that one is used, as itself.
    learn("Pickup|tow:Trailer", { 0.003 })
    t = Vehicles.assess(fakePlayer(fakeVehicle("Pickup", 2.9, 10, "Trailer", nil)), 1000)
    -- 1000 * 0.003 = 3.0 needed, 2.9 held.
    eq(t.state, "unsure") eq(t.from, "context") near(t.need.est, 3.0, 1e-9)
end)

test("a rate kept from before the statistics, one figure, is used for a vehicle on its own only", function()
    Travel.load({})
    Vehicles.fuel = { Old = 0.005 }
    local a = Vehicles.assess(fakePlayer(fakeVehicle("Old", 4, 10)), 1000)
    -- 1000 * 0.005 = 5.0 needed; 4.0 held.
    eq(a.state, "unsure") eq(a.from, "legacy") near(a.need.est, 5.0, 1e-9) eq(a.n, nil, "no drives are made up for it")
    eq(Vehicles.assess(fakePlayer(fakeVehicle("Old", 4, 10, "Trailer")), 1000).state, "unlearned", "never for towing")
    Vehicles.fuel = {}
end)

test("the distance to go is what is left while followed, else the whole route", function()
    Route.env.position = function() return 0, 0 end
    Route.clear()
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    local saved = Route.remaining
    Route.remaining = function() return nil end
    eq(Vehicles.tilesToGo(), 1000)
    Route.remaining = function() return 400 end
    eq(Vehicles.tilesToGo(), 400)
    Route.remaining = saved
    Route.clear()
end)

-- Dusk -------------------------------------------------------------------------------------------------------
-- A day 60 real minutes long: 24 game hours in 3600 s, so 1 / 150 of an hour a second. 17:00 now, dawn 06:00, dusk 19:00.
local day = { tod = 17, dawn = 6, dusk = 19, perSecond = 24 / 3600 }
local function dusk(est, lo, hi, d) return Dusk.assess(d or day, { est = est, lo = lo, hi = hi }) end

test("an arrival before dusk has the light left, a time or a range", function()
    -- 150 s is one game hour: 18:00, an hour (60 min) before dusk.
    local d = dusk(150)
    eq(d.state, "light") near(d.spare.est, 60, 1e-9)
    -- 75 s is half an hour (17:30, 90 min to spare), 225 s an hour and a half (18:30, 30 min).
    d = dusk(150, 75, 225)
    eq(d.state, "light") near(d.spare.lo, 30, 1e-9) near(d.spare.hi, 90, 1e-9) near(d.spare.est, 60, 1e-9)
    eq(Dusk.text(d, say), "duskLightRange(30 min,1 h 30 min)")
    eq(Dusk.text(dusk(150), say), "duskLight(1 h 00 min)")
end)

test("an arrival after dusk is after dark, whatever end of the range", function()
    -- 450 s is three hours: 20:00. The early end 375 s is 19:30, still after dusk.
    eq(dusk(450).state, "dark") eq(dusk(450, 375, 525).state, "dark")
    eq(Dusk.text(dusk(450), say), "duskDark()")
end)

test("a range that crosses dusk may arrive after dark, with the most light there could be", function()
    -- 225 s is 18:30, 375 s is 19:30: the ends are either side of 19:00.
    local d = dusk(300, 225, 375)
    eq(d.state, "straddle") near(d.best, 30, 1e-9)
    eq(Dusk.text(d, say), "duskMaybeBest(30 min)")
    lacks(Dusk.text(d, say), "duskDark")
end)

test("before dawn is its own kind, not after dark; after dawn the light is counted to today's dusk", function()
    local early = { tod = 4, dawn = 6, dusk = 19, perSecond = 24 / 3600 }
    -- 150 s is 05:00, before dawn. 450 s is 07:00: 12 hours of light to dusk = 720 min.
    eq(dusk(150, nil, nil, early).state, "beforeDawn") eq(Dusk.text(dusk(150, nil, nil, early), say), "duskBeforeDawn()")
    eq(dusk(150, 100, 200, early).state, "beforeDawn", "a range that stays before dawn (04:40 to 05:20)")
    local d = dusk(450, nil, nil, early)
    eq(d.state, "light") near(d.spare.est, 720, 1e-9)
    -- 150 s is 05:00 and 450 s is 07:00: dawn is between them.
    d = dusk(300, 150, 450, early)
    eq(d.state, "straddle", "from before dawn to after it") eq(d.side, "dawn")
    eq(Dusk.text(d, say), "duskMaybeDawn()")
end)

test("a range that holds daylight is a straddle, not dark, however its ends fall", function()
    local early = { tod = 4, dawn = 6, dusk = 19, perSecond = 24 / 3600 }
    -- The early end 150 s is 05:00, the estimate 1800 s is 16:00 (12 h), the late end 2400 s is 20:00 (16 h): both
    -- ends are in the dark and the middle is the day.
    local d = dusk(1800, 150, 2400, early)
    eq(d.state, "straddle") eq(d.side, "both") eq(Dusk.text(d, say), "duskMaybe()")
    -- An early end after dusk is dark; a late end before dawn is before dawn.
    eq(dusk(3000, 2850, 3150, early).state, "dark", "23:00 and 25:00 are both after dusk (19:00)")
end)

test("a sun that never sets is said so; one that never rises is dark", function()
    eq(Dusk.assess({ endless = "day" }, { est = 100 }).state, "endlessDay")
    eq(Dusk.text(Dusk.assess({ endless = "day" }, { est = 100 }), say), "duskEndlessDay()")
    local night = Dusk.assess({ endless = "night" }, { est = 100 })
    eq(night.state, "dark") eq(Dusk.text(night, say), "duskDark()")
    eq(Dusk.why({ endless = "day" }, nil, say)[1], "duskWhyEndlessDay()")
    eq(Dusk.why({ endless = "night" }, nil, say)[1], "duskWhyEndlessNight()")
end)

test("a stop after one whose way is still being worked out has no verdict: its arrival counts a leg not known yet", function()
    Dusk.env.read = function() return day end
    local etas = { { expected = 100, stay = 0, stop = {} }, { expected = 200, stay = 0, working = true, stop = {} },
        { expected = 300, stay = 0, stop = {} }, { expected = 400, stay = 0, stop = {} } }
    local list = Dusk.stops(etas, nil)
    eq(list[1].state, "light") eq(list[2], false) eq(list[3], false, "after the leg that is not worked out") eq(list[4], false)
    Dusk.env.read = function() return nil, "noDusk" end
end)

test("an arrival on the next day's daylight is not known: only today's dusk is read", function()
    local late = { tod = 22, dawn = 6, dusk = 19, perSecond = 24 / 3600 }
    -- 1350 s is nine hours: 31:00, which is 07:00 tomorrow, after dawn (30:00). 22:00 + 3 h = 25:00 is the dark of the night.
    local d = dusk(1350, nil, nil, late)
    eq(d.state, "unknown") eq(d.reason, "nextDay") eq(Dusk.text(d, say), "duskNextDay()")
    eq(dusk(450, nil, nil, late).state, "dark")
    eq(dusk(450, 450, 1350, late).state, "unknown", "a range that reaches into tomorrow's light is not known either")
end)

test("a spare of less than half a minute is said as less than a minute", function()
    local near19 = { tod = 18.995, dawn = 6, dusk = 19, perSecond = 24 / 3600 }
    -- 0.005 h = 0.3 min to dusk now.
    eq(Dusk.text(dusk(0, nil, nil, near19), say), "duskLight(duskUnderMinute())")
end)

test("the arrival at each stop is the driving time plus the stays before it, with the range moved by the same stays", function()
    local etas = { { expected = 100, stay = 0, stop = {} }, { expected = 100, stay = 50, stop = {} }, { expected = 100, stay = 0, working = true, stop = {} } }
    Dusk.env.read = function() return day end
    -- No range: the first is 100 s = 2/3 h (17:40, 80 min to dusk); the second 100 + 50 = 150 s = 1 h (18:00, 60 min).
    local list = Dusk.stops(etas, nil)
    near(list[1].spare.est, 80, 1e-9) near(list[2].spare.est, 60, 1e-9) eq(list[3], false, "a leg being worked out has no arrival")
    -- A range of half to twice the driving time: for the second, 50 + 50 = 100 s to 50 + 200 = 250 s.
    -- 100 s = 2/3 h -> 17:40 -> 80 min of light; 250 s = 1 2/3 h -> 18:40 -> 20 min.
    list = Dusk.stops(etas, function(expected) return expected * 0.5, expected * 2 end)
    near(list[2].spare.lo, 20, 1e-9) near(list[2].spare.hi, 80, 1e-9) near(list[2].spare.est, 60, 1e-9)
    Dusk.env.read = function() return nil, "noDusk" end
end)

test("where the game's dusk cannot be read it is said not known, never guessed", function()
    Dusk.env.read = function() return nil, "noDusk" end
    local list = Dusk.stops({ { expected = 100, stay = 0, stop = {} } }, nil)
    eq(list[1].state, "unknown") eq(Dusk.text(list[1], say), "duskUnknown()")
    eq(Dusk.assess(nil, { est = 5 }).state, "unknown")
    eq(Dusk.why(nil, nil, say)[1], "duskWhyNoDusk()")
end)

test("the day's times are written as a clock", function()
    local lines = Dusk.why({ tod = 17.5, dawn = 6.25, dusk = 19.75, perSecond = 0.01 }, nil, say)
    eq(lines[1], "duskWhyDay(06:15,19:45,17:30)")
end)

-- The game's clock ------------------------------------------------------------------------------------------
UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
getCore = getCore or function() return { getScreenWidth = function() return 1920 end, getOptionContextMenuFont = function() return "Medium" end } end
local routeEnv = Route.env
local Game = require "KnoxAtlas/Game"
local Trip = require "KnoxAtlas/Trip"
local gameVersion = Gas.env.version -- the one Game puts in place
Route.env = routeEnv -- Game put the game's own in place; the tests' stand-ins are put back
local function engine(time, season)
    getGameTime = function() return time end
    getClimateManager = function() return { getSeason = function() return season end } end
end
local function season(over)
    local s = { endlessDay = false, endlessNight = false, dawn = 7.5, dusk = 20.25 }
    for k, v in pairs(over or {}) do s[k] = v end
    return { isEndlessDay = function() return s.endlessDay end, isEndlessNight = function() return s.endlessNight end,
        getDawn = function() return s.dawn end, getDusk = function() return s.dusk end }
end
local function clockOf(tod, perDay) return { getTimeOfDay = function() return tod end, getMinutesPerDay = function() return perDay end } end

test("the game's dawn, dusk and clock are read as the game's own foraging code reads them; a day of 30 real minutes passes 0.8 hours a minute", function()
    engine(clockOf(16.5, 30), season())
    local d = Game.daylight()
    eq(d.tod, 16.5) eq(d.dawn, 7.5) eq(d.dusk, 20.25)
    -- 24 game hours in 30 * 60 = 1800 s.
    near(d.perSecond, 24 / 1800, 1e-12)
end)

test("a world where the sun never sets is read as day, one where it never rises as night: not as unknown", function()
    engine(clockOf(16.5, 30), season({ endlessDay = true }))
    eq(Game.daylight().endless, "day")
    engine(clockOf(16.5, 30), season({ endlessNight = true }))
    eq(Game.daylight().endless, "night")
end)

test("a clock that is not a number, a day of no length or no climate has no dusk to compare with", function()
    engine(clockOf(16.5, 30), season())
    engine(clockOf(16.5, 0), season())
    eq(Game.daylight(), nil, "a day of no length")
    engine(clockOf(0 / 0, 30), season())
    eq(Game.daylight(), nil, "a clock that is not a number")
    engine(clockOf(16.5, 30), season({ dawn = 21, dusk = 20 }))
    eq(Game.daylight(), nil, "dusk before dawn is not a day")
    engine(clockOf(30, 30), season())
    eq(Game.daylight(), nil, "a time of day past 24")
    getClimateManager = function() return nil end
    eq(Game.daylight(), nil, "no climate")
end)

-- Gas stations -------------------------------------------------------------------------------------------------
-- A square holds objects; a pump is an object whose sprite has the property fuelAmount. The level is what the
-- game keeps in the object's own data; the game's own getPipedFuelAmount rolls a level the first time it is asked
-- and is never called.
local rolled = 0
local function object(opts)
    opts = opts or {}
    local o = { getSprite = function() return { getProperties = function() return { has = function(_, name) return name == "fuelAmount" and opts.pump == true end } end } end,
        hasModData = function() return opts.level ~= nil end,
        getModData = function() return { fuelAmount = opts.level } end,
        getPipedFuelAmount = function() rolled = rolled + 1 return 999 end }
    return o
end
local function square(x, y, list)
    return { getX = function() return x end, getY = function() return y end,
        getObjects = function() return { size = function() return #list end, get = function(_, i) return list[i + 1] end } end }
end
local looked, perStep, totalLooked = 0, nil, 0
local loaded = {}
local function fakeSquare(x, y, z)
    looked, totalLooked = looked + 1, totalLooked + 1
    for _, b in ipairs(loaded) do
        if x >= b.x1 and x < b.x2 and y >= b.y1 and y < b.y2 then return square(x, y, b.at and b.at[x .. "," .. y] or { object({}) }) end
    end
    return nil
end

local function station(id, x, y, w, h) return { id = id, x = x, y = y, x2 = x + w, y2 = y + h, cx = x + w / 2, cy = y + h / 2, title = "Gas station", kind = "gasstore", rooms = { gasstore = 1 } } end
-- The route is the straight line from (0, 0) to (1000, 0), so a point is as far from it as its y where x is in 0..1000.
local function setWorld(list)
    World.buildings, World.byId, World.byRoom = {}, {}, { gasstore = {} }
    for i, b in ipairs(list) do
        World.buildings[i], World.byId[b.id] = b, b
        World.byRoom.gasstore[#World.byRoom.gasstore + 1] = i
    end
end
local function run(known, reach)
    local step, out = Gas.job(known)
    local steps = 0
    repeat
        looked = 0
        local done = step()
        steps = steps + 1
        perStep = math.max(perStep or 0, looked)
        if steps > 5000 then error("the job never ends") end
    until done
    -- Shown: made current to where the player is and the tank as it is.
    assert(Gas.publish(out, reach))
    return out, steps
end

local function straight()
    Route.env.position = function() return 0, 0 end
    Route.clear() Route.goTo({ name = "Far", x = 1000, y = 0 })
    Gas.env.lineStepper = Route.lineStepper
    Gas.env.version = function() return Route.version end
    Gas.env.progress = Route.progress
    Gas.env.busy = function() return false end
    Gas.env.position = function() return 0, 0 end
    Gas.env.infinite = function() return false end
    Gas.env.square = function() return nil end
end
-- A line given as flat points, taken a few at a time as the route's is.
local function stepperOf(pts)
    return function()
        local at = 1
        return function(limit)
            if at > #pts then return nil end
            local out = {}
            while at <= #pts and #out < limit * 2 do out[#out + 1], out[#out + 2] = pts[at], pts[at + 1] at = at + 2 end
            return out
        end
    end
end

test("stations are listed nearest along the route first, with those far off, undiscovered, or behind left out", function()
    straight()
    -- Middles at y 45 (x 405), 25 (x 705), 3000 (beyond the reach), 10 (undiscovered), and (-300, 105): behind the start of the line.
    setWorld({ station("s1", 400, 40, 10, 10), station("s2", 700, 20, 10, 10), station("s3", 500, 2995, 10, 10), station("s4", 300, 5, 10, 10), station("s5", -305, 100, 10, 10) })
    local out = run(function(b) return b.id ~= "s4" end)
    eq(out.found, 2, "two within reach and ahead") eq(out.behind, 1, "one behind the start, not offered")
    eq(out.list[1].building.id, "s1") near(out.list[1].off, 45, 1e-9) near(out.list[1].ahead, 405, 1e-9, "the nearer along the route, though the farther off it")
    eq(out.list[2].building.id, "s2") near(out.list[2].off, 25, 1e-9) near(out.list[2].ahead, 705, 1e-9)
    Route.clear()
end)

test("only what is left of the route counts: road already driven is not measured, and a station behind the player is dropped", function()
    straight()
    setWorld({ station("s1", 400, 40, 10, 10), station("s2", 700, 20, 10, 10) })
    -- The player is 500 tiles along the leg: the line left is (500, 0) to (1000, 0).
    Route.plan.active = true
    local leg = Route.legs[1]
    leg.cum, leg.index, leg.at = { 0, 1000 }, 1, 500
    local line = Route.remainingLine()
    eq(#line, 4) near(line[1], 500) near(line[2], 0) near(line[3], 1000) near(line[4], 0)
    local out = run(nil)
    -- s1 (middle x 405) is 95 behind the player; s2 (x 705) is 205 ahead and 25 off.
    eq(out.found, 1) eq(out.behind, 1) eq(out.list[1].building.id, "s2")
    near(out.list[1].ahead, 205, 1e-9) near(out.list[1].off, 25, 1e-9)
    Route.plan.active = false
    Route.clear()
end)

test("a station is measured along a bent line left to go, not by a straight line to the end", function()
    straight()
    setWorld({ station("b1", 105, 55, 10, 10) }) -- the middle is (110, 60)
    Gas.env.lineStepper = stepperOf({ 0, 0, 100, 0, 100, 100 })
    local out = run(nil)
    -- The nearest point is (100, 60) on the second part: 10 off, 100 + 60 = 160 along.
    near(out.list[1].off, 10, 1e-9) near(out.list[1].ahead, 160, 1e-9)
    Route.clear()
end)

test("whether a station is past what the tank reaches counts the way from the route, not only the way along it", function()
    -- Gas.past(least way there can be, way along the route and then a straight line off it, reach).
    local reach = { lo = 500, est = 600, hi = 800 }
    eq(Gas.past(400, 450, reach), nil, "within the low end")
    eq(Gas.past(500, 500, reach), nil, "as far as the low end")
    eq(Gas.past(400, 700, reach), "low", "the way along and off is past the low end")
    eq(Gas.past(900, 900, reach), "range", "even the least way is past the most the tank reaches")
    eq(Gas.past(500, 700, { est = 600 }), "estimate", "one estimate and no range")
    eq(Gas.past(500, 550, { est = 600 }), nil)
    eq(Gas.past(500, 500, nil), nil, "no reach known: nothing said")
    straight()
    -- A station whose middle is (105, 1400): 105 along the route but 1400 off it.
    setWorld({ station("far", 100, 1395, 10, 10) })
    local out = run(nil, { lo = 100, hi = 200 })
    near(out.list[1].ahead, 105, 1e-9) near(out.list[1].off, 1400, 1e-9)
    -- The vehicle is at (0, 0): the straight line to it is sqrt(105^2 + 1400^2) = 1404.0 > 200. The way along alone (105)
    -- would not have said so.
    eq(out.list[1].past, "range")
    out = run(nil, { lo = 1000, hi = 1300 })
    eq(out.list[1].past, "range", "1404 is past 1300 too")
    -- Between: the least way (1404) is within the most (2000), the way along and off (105 + 1400 = 1505) past the least (1300).
    out = run(nil, { lo = 1300, hi = 2000 })
    eq(out.list[1].past, "low")
    out = run(nil, { lo = 1600, hi = 2000 })
    eq(out.list[1].past, nil, "1505 is within the least the tank reaches")
    -- Words.
    setWorld({ station("s1", 400, 40, 10, 10), station("s2", 700, 20, 10, 10) })
    out = run(nil, { lo = 100, hi = 600 })
    eq(out.list[1].past, "low") eq(out.list[2].past, "range")
    eq(Gas.aheadText(out.list[2], say, function(d) return d .. "t" end), "gasAhead(705t), gasPastRange()")
    eq(Gas.aheadText({ ahead = 10 }, say, tostring), "gasAhead(10)")
    Route.clear()
end)

test("a station on loaded squares is looked at square by square; one that is not loaded is not looked at and its pumps are not known", function()
    straight()
    rolled, perStep, totalLooked = 0, nil, 0
    -- s1 loaded with pumps on three squares: one holds 120, one 0, one has no level kept. s2's middle is not loaded.
    local s1, s2 = station("s1", 400, 40, 10, 10), station("s2", 700, 20, 10, 10)
    setWorld({ s1, s2 })
    loaded = { { x1 = 394, y1 = 34, x2 = 416, y2 = 56, at = {
        ["398,36"] = { object({ pump = true, level = 120 }) },
        ["412,52"] = { object({ pump = true }), object({}) },
        ["405,45"] = { object({ pump = true, level = 0 }) } } } }
    Gas.env.square = fakeSquare
    local out, steps = run(nil)
    local b, a = out.list[1], out.list[2]
    eq(b.building.id, "s1") eq(b.loaded, true) eq(#b.pumps, 3) eq(b.skipped, 0) eq(b.squares, 484)
    eq(a.building.id, "s2") eq(a.loaded, false) eq(#a.pumps, 0)
    local c = Gas.count(b)
    eq(c.pumps, 3) eq(c.fuel, 1, "the one kept at 120") eq(c.empty, 1, "the one kept at 0") eq(c.unknown, 1, "no level kept: not known")
    eq(rolled, 0, "the game's own call, which rolls a level the first time, is never made")
    -- Looked at: the middle of each station (2) and, for s1 only, the building's 10 x 10 and 6 tiles all round: 22 x 22 = 484.
    -- A station with the middle not loaded costs one look and no more.
    eq(totalLooked, 2 + 484)
    eq(Gas.pumpsText(a, say), "gasNotLoaded()")
    eq(Gas.pumpsText(b, say), "gasPumps(3,1,1,1)")
    assert(steps > 1, "more than one step")
    assert(perStep <= Gas.UNITS, "a step looked at " .. tostring(perStep) .. " squares, over " .. Gas.UNITS)
    Route.clear()
end)

test("a station only partly on loaded squares says so: squares not there are counted, not passed over", function()
    straight()
    local s1 = station("s1", 400, 40, 10, 10)
    setWorld({ s1 })
    -- Columns 394 to 409 are loaded (16 of the 22), so 6 x 22 = 132 of 484 squares are not there; the middle (405, 45) is.
    loaded = { { x1 = 394, y1 = 34, x2 = 410, y2 = 56, at = { ["398,36"] = { object({ pump = true, level = 5 }) } } } }
    Gas.env.square = fakeSquare
    local out = run(nil)
    local s = out.list[1]
    eq(s.loaded, true) eq(s.squares, 484) eq(s.skipped, 132)
    eq(Gas.pumpsText(s, say), "gasPumpsOne(1,1,0,0); gasPartly(132,484)")
    -- Nothing found on a part of the squares is not nothing found.
    loaded = { { x1 = 394, y1 = 34, x2 = 410, y2 = 56 } }
    out = run(nil)
    eq(Gas.pumpsText(out.list[1], say), "gasNoPumps(); gasPartly(132,484)")
    Route.clear()
end)

test("where the sandbox says pumps never run dry every pump seen has fuel, and an unlooked-at station says so", function()
    straight()
    Gas.env.infinite = function() return true end
    local s1, s2 = station("s1", 400, 40, 10, 10), station("s2", 700, 20, 10, 10)
    setWorld({ s1, s2 })
    loaded = { { x1 = 394, y1 = 34, x2 = 416, y2 = 56, at = { ["398,36"] = { object({ pump = true }) }, ["412,52"] = { object({ pump = true, level = 0 }) } } } }
    Gas.env.square = fakeSquare
    local out = run(nil)
    eq(Gas.count(out.list[1]).fuel, 2)
    eq(Gas.pumpsText(out.list[2], say), "gasNotLoadedInfinite()")
    Gas.env.infinite = function() return false end
    Route.clear()
end)

test("a loaded station with no pump on its squares says no pump was found, not that it has no fuel", function()
    straight()
    local s1 = station("s1", 400, 40, 10, 10)
    setWorld({ s1 })
    loaded = { { x1 = 394, y1 = 34, x2 = 416, y2 = 56 } }
    Gas.env.square = fakeSquare
    local out = run(nil)
    eq(#out.list[1].pumps, 0) eq(Gas.pumpsText(out.list[1], say), "gasNoPumps()")
    Route.clear()
end)

test("no more than the limit are offered, the shortest way there first, and how many were within reach is kept", function()
    straight()
    local list = {}
    -- Middles at x 135 + 10 i, y 200 - 15 i: ahead 135 + 10 i, off 200 - 15 i, so the way (ahead + off) is 335 - 5 i: the
    -- shortest is i = 11 (245 + 35 = 280).
    for i = 1, 11 do list[i] = station("s" .. i, 130 + i * 10, 195 - i * 15, 10, 10) end
    setWorld(list)
    local out = run(nil)
    eq(out.found, 11) eq(#out.list, Gas.LIMIT)
    eq(out.list[1].building.id, "s11") near(out.list[1].ahead, 245, 1e-9) near(out.list[1].off, 35, 1e-9)
    eq(out.list[8].building.id, "s4", "the eighth by the way there: i = 4, 175 ahead and 140 off, 315")
    for i = 2, #out.list do assert(out.list[i - 1].way <= out.list[i].way, "ordered by the way there") end
    Route.clear()
end)

test("every station near the line is measured, so those behind or to the side never take the places of those ahead", function()
    straight()
    -- The player is 500 along the route. Twelve stations are 5 off it and behind (middles at x 305 to 360), and one is 40 off it ahead
    -- (middle (705, 40)): 205 ahead.
    Route.plan.active = true
    local leg = Route.legs[1]
    leg.cum, leg.index, leg.at = { 0, 1000 }, 1, 500
    local list = {}
    for i = 1, 12 do list[i] = station("c" .. i, 300 + i * 5 - 5, 0, 10, 10) end
    list[13] = station("t", 700, 35, 10, 10)
    setWorld(list)
    local out = run(nil)
    eq(out.behind, 12) eq(out.found, 1) eq(#out.list, 1) eq(out.list[1].building.id, "t")
    near(out.list[1].ahead, 205, 1e-9) near(out.list[1].off, 40, 1e-9)
    Route.plan.active = false
    Route.clear()
end)

test("a player standing exactly on a vertex of the line still leaves the stations behind out", function()
    straight()
    Route.legs[1].pts = { 0, 0, 500, 0, 1000, 0 }
    Route.prepareLeg(Route.legs[1])
    Route.plan.active = true
    setWorld({ station("behind", 295, 35, 10, 10), station("ahead", 745, 35, 10, 10) }) -- middles (300, 40) and (750, 40)
    for _, at in ipairs({ 499, 500, 501 }) do
        local leg = Route.legs[1]
        leg.cum, leg.index, leg.at = { 0, 500, 1000 }, (at <= 500 and 1 or 2), at
        local line = Route.remainingLine()
        -- No point twice: from 500 the line is (500, 0) and (1000, 0), two points.
        if at == 500 then eq(#line, 4) near(line[1], 500) near(line[3], 1000) end
        local out = run(nil)
        eq(out.behind, 1, "the one 200 behind at " .. at) eq(out.found, 1) eq(out.list[1].building.id, "ahead")
        near(out.list[1].ahead, 750 - at, 1e-9, "ahead at " .. at)
    end
    Route.plan.active = false
    Route.clear()
end)

test("the busiest step of the job does not grow with the length of the line, counted in Lua VM instructions", function()
    -- 40 stations 30 off a straight line of N points (N segments of length 1), taken in as the route's is. A step is
    -- counted by a hook of count 1, so the figure does not depend on the machine.
    local busiest = {}
    for _, N in ipairs({ 800, 4000, 12000 }) do
        local list = {}
        for i = 1, 40 do list[i] = station("s" .. i, i * 50, 25, 10, 10) end
        setWorld(list)
        local pts = {}
        for i = 0, N do pts[#pts + 1] = i pts[#pts + 1] = 0 end
        straight()
        Gas.env.lineStepper = stepperOf(pts)
        Gas.env.version = function() return 1 end
        local step = Gas.job(nil)
        local worst, count, steps = 0, 0, 0
        debug.sethook(function() count = count + 1 end, "", 1)
        repeat
            count = 0
            local done = step()
            steps = steps + 1
            if count > worst then worst = count end
        until done or steps > 100000
        debug.sethook()
        assert(steps < 100000, "the job ended")
        busiest[N] = worst
    end
    -- A step is bounded: at most Gas.UNITS units, each of at most a few hundred instructions, and 12,000 points cost no
    -- more in one step than 800.
    assert(busiest[12000] <= busiest[800] * 1.5, "12,000 points: " .. busiest[12000] .. ", 800 points: " .. busiest[800])
    assert(busiest[12000] <= 30000, "the busiest step took " .. busiest[12000] .. " instructions")
    Route.clear()
end)

test("a leg finished while the route is worked out makes an answer stale; a leg still being worked out ends the job at once saying so", function()
    straight()
    Gas.env.version = gameVersion -- the one the game's own wiring gives: the route's number and its legs'
    setWorld({ station("s1", 400, 40, 10, 10) })
    local step, out = Gas.job(nil)
    while not step() do end
    eq(Gas.valid(out), true)
    -- A leg finished by the search bumps only the legs' number, not the route's.
    local number = Route.version
    Route.legSerial = (Route.legSerial or 0) + 1
    eq(Route.version, number) eq(Gas.valid(out), false, "the legs it was measured on are not the legs now")
    local ok, why = Gas.publish(out, nil)
    eq(ok, nil) eq(why, "stale")
    -- Begun while a leg is pending: it ends at once saying so, and does not wait; looking again once the route is ready finds them.
    local busy = true
    Gas.env.busy = function() return busy end
    step, out = Gas.job(nil)
    eq(step(), true, "done at once, not held waiting")
    eq(out.working, true) eq(out.found, 0)
    eq(select(2, Gas.publish(out, nil)), "working")
    busy = false
    eq(select(2, Gas.publish(out, nil)), "working", "the answer made while it was pending stays 'working': look again")
    step, out = Gas.job(nil)
    local guard = 0
    while not step() do guard = guard + 1 if guard > 500 then error("never done") end end
    eq(out.found, 1) eq(out.working, nil) eq(Gas.publish(out, nil), true)
    Route.clear()
end)

test("an answer is moved on to where the player has got to: a station passed since is dropped, the way ahead is less, the flags follow the tank now", function()
    straight()
    setWorld({ station("s1", 400, 40, 10, 10), station("s2", 700, 20, 10, 10) }) -- ahead 405 and 705
    local progress = 0
    Gas.env.progress = function() return progress end
    local step, out = Gas.job(nil)
    while not step() do end
    eq(#out.list, 2)
    -- 450 tiles are driven while the menu was open: s1 (405) is passed, s2 (705) is 255 ahead.
    progress = 450
    eq(Gas.publish(out, { lo = 100, hi = 300 }), true)
    eq(#out.list, 1) eq(out.list[1].building.id, "s2") near(out.list[1].ahead, 255, 1e-9) eq(out.behind, 1)
    -- The least way is the straight line from the vehicle: (0, 0) to (705, 25) is 705.4 > 300, past even the most the tank reaches.
    eq(out.list[1].past, "range")
    -- Published again with a tank that reaches further: made again from that.
    eq(Gas.publish(out, { lo = 800, hi = 1200 }), true)
    eq(out.list[1].past, nil, "255 + 25 = 280 and 705.4 are both within 800")
    Route.clear()
end)

test("fuel is not judged while a leg of the route is being worked out", function()
    -- With the tank below the least the route needs, a placeholder line must not say "may not reach".
    local working = assess({ tank = 1.0, working = true })
    eq(working.state, "working") eq(assess({ tank = false, working = true }).state, "working")
    local l = Fuel.lines(working, say, tostring)
    eq(l.title, "fuelTitleWorking()") eq(l.lines[1], "fuelWorking()") eq(l.tone, nil)
    eq(Fuel.hud(working, say), nil)
    eq(assess({ tank = 1.0, working = false }).state, "short")
    eq(assess({ tiles = 0, tank = 1.0, working = true }).state, "noRoute", "nothing to go is nothing to work out")
    -- From the vehicle: a leg pending in the route.
    Route.env.position = function() return 0, 0 end
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    Travel.load({})
    learn("Car", { 0.0015, 0.002, 0.0025 })
    local player = fakePlayer(fakeVehicle("Car", 1.0, 10))
    eq(Vehicles.assess(player, 1000).state, "short")
    Route.legs[1].pending = true
    eq(Vehicles.assess(player, 1000).state, "working")
    Route.legs[1].pending = nil
    Route.busy = true
    eq(Vehicles.assess(fakePlayer(fakeVehicle("Car", 1.0, 10)), 1000).state, "working")
    Route.busy = false
    Route.clear() Route.resetUndo()
end)

test("a route that changes while the stations are looked for starts the work again, and an answer for the old route is not shown", function()
    straight()
    local number = 1
    Gas.env.version = function() return number end
    setWorld({ station("s1", 400, 40, 10, 10), station("s2", 700, 20, 10, 10) })
    local step, out = Gas.job(nil, nil)
    step() -- begun
    eq(out.version, 1) eq(out.restarts, 0)
    number = 2 -- the route was worked out again
    local guard = 0
    while not step() do guard = guard + 1 if guard > 500 then error("never done") end end
    eq(out.restarts, 1, "begun again once") eq(out.version, 2) eq(Gas.valid(out), true) eq(#out.list, 2)
    number = 3 -- changed after it was done, before it was shown
    eq(Gas.valid(out), false)
    Route.clear()
end)

-- The route's menu and rows ---------------------------------------------------------------------------------------
getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
local Actions = require "KnoxAtlas/ui/Actions"
local Navigate = require "KnoxAtlas/ui/Navigate"
Route.env, Trip.env = routeEnv, Trip.env
Game.distance = function(d) return tostring(math.floor(d + 0.5)) .. "m" end
Game.known = function() return true end
Game.steadySpeed = function() return nil end

local function find(list, id) for _, a in ipairs(list) do if a.id == id then return a end end end

test("the gas stations action is offered for a vehicle on a route whose fuel may not reach or is unsure, and for nothing else", function()
    Game.ready, Game.loaded = true, true
    Route.env.position = function() return 0, 0 end
    Route.env.driving = function() return true end
    Route.clear() Route.resetUndo()
    local action = find(Actions.routeChildren(), "gas")
    local ok, why = action.when({})
    eq(ok, false) eq(why, "no route to go")
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    local saved = Game.player
    Game.player = function() return nil end
    ok, why = action.when({})
    eq(ok, false) eq(why, "not in a vehicle")
    Travel.load({})
    learn("Car", { 0.0015, 0.002, 0.0025 })
    local function offered(fuel) Game.player = function() return fakePlayer(fakeVehicle("Car", fuel, 10)) end return (action.when({})) end
    -- 1000 tiles: the need is 1.5 to 2.5.
    eq(offered(1.0), true, "short")
    eq(offered(2.0), true, "unsure")
    eq(offered(3.0), false, "enough")
    Travel.load({})
    local _, reason = action.when({})
    eq(offered(3.0), false) eq(reason, "fuel: unlearned", "no rate learned: neither short nor unsure, so not offered")
    Game.player = saved
    Route.clear()
end)

test("the action finds the stations near what is left of the route and offers each as a stop the way other places are added", function()
    Game.ready, Game.loaded = true, true
    Route.env.position = function() return 0, 0 end
    Route.env.driving = function() return true end
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    Gas.env.lineStepper = Route.lineStepper
    Gas.env.version = function() return Route.version end
    Gas.env.progress = Route.progress
    Gas.env.busy = function() return false end
    Gas.env.position = function() return 0, 0 end
    Gas.env.infinite = function() return false end
    Gas.env.square = function() return nil end
    local s1, s2 = station("s1", 400, 40, 10, 10), station("s2", 700, 20, 10, 10)
    s1.title, s2.title = "Gas 2 Go", "Fossoil"
    setWorld({ s1, s2 })
    local saved, discovered = Game.player, Game.discovered
    Game.discovered = function() return function() return true end end
    -- A tank of 1.0 of 10 where the rate is 0.0015 to 0.0025 a tile: it goes 1.0 / 0.0025 = 400 tiles at the least and
    -- 1.0 / 0.0015 = 666.67 at the most.
    Travel.load({})
    learn("Car", { 0.0015, 0.002, 0.0025 })
    Game.player = function() return fakePlayer(fakeVehicle("Car", 1.0, 10)) end
    local action = find(Actions.routeChildren(), "gas")
    local step, out = action.job({})
    local guard = 0
    while not step() do guard = guard + 1 if guard > 2000 then error("never done") end end
    local rows = action.children({}, out)
    -- Nearest along the route first: Gas 2 Go (405 ahead, 45 off) is past the least the tank reaches (400); Fossoil
    -- (705 ahead, 25 off) is past even the most (666.67). Neither is loaded, so their pumps are not known.
    -- The row says which, how far ahead and whether the tank reaches: the distance off the route and what is known of the
    -- pumps are information rows inside it (the one label would be some 200 characters, with the verdict in the middle).
    eq(rows[1].label, "gasRow(Gas 2 Go,gasAhead(405m), gasPastLow())")
    eq(rows[2].label, "gasRow(Fossoil,gasAhead(705m), gasPastRange())")
    lacks(rows[1].label, "gasNotLoaded") lacks(rows[1].label, "45m")
    local inside = rows[1].children()
    eq(inside[1].info, true) eq(inside[1].label, "gasOff(45m)") eq(inside[2].info, true) eq(inside[2].label, "gasNotLoaded()")
    eq(inside[3].id, "show")
    eq(string.sub(rows[#rows].id, 1, 4), "note", "that a level is unknown unless seen is said") eq(rows[#rows].info, true)
    -- Adding one: "wherever it fits best" puts it in the route as a stop of its own, named for the station.
    local choices = rows[2].children()
    local add = find(choices, "stop.best")
    eq(add.label, "gasAdd(stop_best())")
    eq(#Route.plan.stops, 1)
    eq(add.run({}), "best")
    eq(#Route.plan.stops, 2)
    local names = {}
    for _, s in ipairs(Route.plan.stops) do names[#names + 1] = s.name end
    eq(table.concat(names, ","), "Fossoil,Far", "added where it fits best: on the way, before the end")
    -- An answer for a route that has changed since is not shown: one row says so.
    local step2, out2 = action.job({})
    while not step2() do end
    Gas.env.version = function() return -1 end
    local stale = action.children({}, out2)
    eq(#stale, 1) eq(stale[1].label, "gasStale()") eq(stale[1].info, true)
    Gas.env.version = function() return Route.version end
    Game.player, Game.discovered = saved, discovered
    Route.clear() Route.resetUndo()
end)

test("with no station near the route the menu says none was found, not an empty list", function()
    Route.env.position = function() return 0, 0 end
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    Gas.env.lineStepper = Route.lineStepper
    Gas.env.version = function() return Route.version end
    Gas.env.progress = Route.progress
    Gas.env.busy = function() return false end
    Gas.env.position = function() return 0, 0 end
    setWorld({})
    local saved, savedPlayer = Game.discovered, Game.player
    Game.player = function() return nil end
    Game.discovered = function() return function() return true end end
    local action = find(Actions.routeChildren(), "gas")
    local step, out = action.job({})
    while not step() do end
    local rows = action.children({}, out)
    eq(rows[1].label, "gasNone(1500m)") eq(rows[1].info, true)
    Game.discovered, Game.player = saved, savedPlayer
    Route.clear() Route.resetUndo()
end)

test("the route's rows say the fuel the rest needs, and the light at each stop and the end", function()
    Route.env.position = function() return 0, 0 end
    Route.env.driving = function() return true end
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    local pace = Route.pace.drive
    Route.pace.drive = 10 -- 1000 tiles take 100 s
    Travel.load({})
    learn("Car", { 0.0015, 0.002, 0.0025 })
    local saved, savedRead = Game.player, Dusk.env.read
    Game.player = function() return fakePlayer(fakeVehicle("Car", 2.0, 10)) end
    -- 17:00 now in a day of 60 real minutes: 100 s is 2/3 of a game hour, so 17:40, and 80 minutes to dusk at 19:00.
    Dusk.env.read = function() return day end
    local a, lines = Navigate.fuel()
    eq(a.state, "unsure")
    eq(lines.title, "fuelTitleUnsure()") eq(lines.lines[1], "fuelRow(fuelNeedRange(20%,15%,25%),20%)")
    local byStop, atEnd = Navigate.dusk(Route.etas(nil, nil))
    eq(atEnd, "duskLight(1 h 20 min)")
    eq(byStop[Route.plan.stops[1].id], atEnd, "the one stop is the end")
    local view = Navigate.view(nil, nil)
    local fuelRow, stopRow
    for _, row in ipairs(view.rows) do
        if row.icon == "map_fuel" then fuelRow = row end
        if row.number then stopRow = row end
    end
    eq(fuelRow.title, "fuelTitleUnsure()") eq(fuelRow.lines[1], lines.lines[1]) eq(fuelRow.sub, nil)
    -- The light is a line of its own under the stop's distance and time, not the end of one line cut to fit.
    eq(stopRow.sub, nil) eq(stopRow.lines[2], "duskLight(1 h 20 min)") has(stopRow.lines[1], "etaExpected", "the stop's row")
    lacks(stopRow.lines[1], "duskLight")
    -- The dusk not readable: said, on the stop.
    Dusk.env.read = function() return nil, "noDusk" end
    view = Navigate.view(nil, nil)
    for _, row in ipairs(view.rows) do if row.number then stopRow = row end end
    eq(stopRow.lines[2], "duskUnknown()")
    -- Not in a vehicle: no fuel row at all.
    Game.player = function() return fakePlayer(nil) end
    eq(Navigate.fuel(), nil)
    Game.player, Dusk.env.read = saved, savedRead
    Route.pace.drive = pace
    Route.clear() Route.resetUndo()
end)

test("what the fuel and light rest on is explained, in a vehicle and not", function()
    Route.env.position = function() return 0, 0 end
    Route.env.driving = function() return true end
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    Travel.load({})
    learn("Car", { 0.0015, 0.002, 0.0025 })
    local saved, savedRead = Game.player, Dusk.env.read
    Dusk.env.read = function() return day end
    local about = find(Actions.routeChildren(), "fuelAbout")
    eq(about.when(), true)
    Game.player = function() return fakePlayer(fakeVehicle("Car", 1.0, 10)) end
    local text = {}
    for _, row in ipairs(about.children()) do eq(row.info, true) text[#text + 1] = row.label end
    local all = table.concat(text, " ")
    has(all, "fuelWhyShort(15%)") has(all, "duskWhyDay(06:00,19:00,17:00)")
    Game.player = function() return nil end
    text = {}
    for _, row in ipairs(about.children()) do text[#text + 1] = row.label end
    has(table.concat(text, " "), "fuelNoVehicle()")
    Game.player, Dusk.env.read = saved, savedRead
    Route.clear() Route.resetUndo()
    eq((about.when()), false)
end)

-- Nothing cut off, and the panel made again when the tank changes --------------------------------------------------
-- The mod's own English strings, with %1 and %2 put in as getText does, and a stand-in font in which every
-- character is 7 px wide (the game's real widths were not measured here): the rows break their lines by
-- measuring, so what is asserted holds for any width: no title and no line is wider than the room it is drawn in.
local Json = require "KnoxAtlas/Json"
local strings
do
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    strings = assert(Json.decode(f:read("*a")))
    f:close()
end
local function realText(key, ...)
    local text = assert(strings[key], key)
    for i, v in ipairs({ ... }) do text = string.gsub(text, "%%" .. i, (string.gsub(v, "%%", "%%%%"))) end
    return text
end
package.preload["ISUI/ISPanelJoypad"] = function() return true end
package.preload["ISUI/ISButton"] = function() return true end
package.preload["ISUI/ISPanel"] = function() return true end
ISPanelJoypad = { derive = function(self) return setmetatable({}, { __index = self }) end, setWidth = function(o, w) o.width = w end }
ISPanel = ISPanelJoypad
getTexture = function() return {} end
isClient = function() return false end
local Rows = require "KnoxAtlas/ui/Rows"
local Theme = require "KnoxAtlas/ui/Theme"
local Dock = require "KnoxAtlas/ui/Dock"
Route.env, Trip.env = routeEnv, Trip.env
local Select = require "KnoxAtlas/ui/Select"

-- Every title and every line of the rows fits the room they are drawn in at the dock's widths, and no word is lost.
local function fits(rows, what)
    for _, width in ipairs({ 398, 346 }) do
        for _, row in ipairs(rows) do
            if not row.header then
                local x, right = Rows.textSpan(row, width, Theme.row)
                local room = right - x
                Rows.layout(row, width)
                assert(Theme.width(row.title) <= room, what .. " at " .. width .. ": the title is cut: " .. row.title)
                if row.lines then
                    local said = {}
                    for _, line in ipairs(row.wrapped) do
                        assert(Theme.width(line) <= room, what .. " at " .. width .. ": a line is cut: " .. line)
                        said[#said + 1] = line
                    end
                    local want = {}
                    for _, line in ipairs(row.lines) do want[#want + 1] = line end
                    eq((string.gsub(table.concat(said, " "), "%s+", " ")), (string.gsub(table.concat(want, " "), "%s+", " ")), what .. ": every word, in order")
                end
            end
        end
    end
end

test("the fuel and the light have rows of their own, the verdict first, and none of it is cut at the dock's widths", function()
    Route.env.position = function() return 0, 0 end
    Route.env.driving = function() return true end
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    local pace = Route.pace.drive
    Route.pace.drive = 1000 / 300 -- 1000 tiles take 300 s
    Travel.load({})
    learn("Car", { 0.0015, 0.002, 0.0025 })
    -- Five trips that each took a fifth longer than expected make a range for the next.
    for _ = 1, 5 do Travel.addLeg(100, 120) end
    local lo, hi = Travel.interval(300)
    assert(lo and hi and lo < 300 and hi > 300, "a range around 300 s")
    local savedPlayer, savedRead, savedText, savedDistance = Game.player, Dusk.env.read, getText, Game.distance
    getText = realText
    Game.distance = function(d) return string.format("%d m", math.floor(d + 0.5)) end
    Game.player = function() return fakePlayer(fakeVehicle("Car", 1.0, 10)) end
    -- 17:00, a day of 60 real minutes: the range 300 s to 454 s is 2 to 3 game hours away: it crosses dusk at 19:00.
    Dusk.env.read = function() return day end
    local ok, why = pcall(function()
        local view = Dock.tripView()
        -- The route's own line is the distance and the time: no fuel and no light cut off the end of it.
        lacks(view.sub, "Fuel") lacks(view.sub, "light") lacks(view.sub, "dark")
        local fuel, light, stop
        for _, row in ipairs(view.rows) do
            if row.icon == "map_fuel" then fuel = row end
            if row.title == "Light at the end" then light = row end
            if row.number then stop = row end
        end
        assert(fuel and light and stop, "a fuel row, a light row and the stop")
        -- 1000 tiles at 0.0015 to 0.0025 need 1.5 to 2.5 of 10 units; the tank holds 1.0: below the low end.
        eq(fuel.title, "Fuel: may not reach") eq(fuel.lines[1], "Needs about 20% (15% to 25%), tank 10%")
        has(light.lines[1], "may arrive after dark (at best") has(stop.lines[2], "may arrive after dark (at best")
        assert(Theme.width(light.lines[1]) > 398 - 12 - 42, "the sentence is longer than the room, so it must be wrapped")
        fits(view.rows, "the route's rows")
        -- Navigate's rows, the same.
        local nav = Navigate.view(nil, nil)
        fits(nav.rows, "Navigate's rows")
    end)
    getText, Game.distance, Game.player, Dusk.env.read = savedText, savedDistance, savedPlayer, savedRead
    Route.pace.drive = pace
    Route.clear() Route.resetUndo()
    if not ok then error(why, 0) end
end)

test("the panel is made again when the vehicle or its tank changes by a per cent; the ten-minute step is for the route and Navigate views only", function()
    Route.clear() Route.resetUndo()
    Route.env.position = function() return 0, 0 end
    Route.goTo({ name = "Far", x = 1000, y = 0 })
    local age = 100
    local savedTime, savedPlayer = getGameTime, Game.player
    getGameTime = function() return { getWorldAgeHours = function() return age end } end
    local vehicle = fakeVehicle("Car", 2.0, 10)
    vehicle.getKeyId = function() return 7 end
    local player = fakePlayer(vehicle)
    Game.player = function() return player end
    local before = Dock.stamp({})
    -- A refuel: 2.0 of 10 is 20%; 2.04 is still 20%; 2.5 is 25%.
    local tank = 2.0
    local fuelled = { getContainerContentAmount = function() return tank end, getContainerCapacity = function() return 10 end }
    vehicle.getPartById = function(_, id) if id == "GasTank" then return fuelled end return nil end
    eq(Dock.stamp({}), before, "the same per cent")
    tank = 2.04
    eq(Dock.stamp({}), before, "a hundredth is not a per cent")
    tank = 2.5
    assert(Dock.stamp({}) ~= before, "a refuel changes it")
    tank = 2.0
    -- Another vehicle with the same tank.
    local other = fakeVehicle("Car", 2.0, 10)
    other.getKeyId = function() return 8 end
    player = fakePlayer(other)
    assert(Dock.stamp({}) ~= before, "another vehicle changes it")
    player = fakePlayer(vehicle)
    eq(Dock.stamp({}), before)
    -- Ten game minutes (1/6 of an hour) move the route's panel on; an hour is the step of the others.
    age = 100 + 1 / 6 + 0.001
    assert(Dock.stamp({}) ~= before, "ten minutes move the route's panel on")
    Select.current = { version = 1 }
    age = 100
    local selected = Dock.stamp({})
    age = 100 + 1 / 6 + 0.001
    eq(Dock.stamp({}), selected, "a view of something chosen does not change in ten minutes")
    age = 101
    assert(Dock.stamp({}) ~= selected, "it does in an hour (reminders)")
    Select.current = nil
    getGameTime, Game.player = savedTime, savedPlayer
    Route.clear() Route.resetUndo()
end)

test("a lookup begun while the route is being worked out does not hold up the work that finishes the route", function()
    -- The real work queue: the gas job first, then a job that finishes the route (as Route.calculate queues). Before, the gas job
    -- waited at the head of the queue and the route job behind it never advanced.
    local Work = require "KnoxAtlas/Work"
    straight()
    setWorld({ station("s1", 400, 40, 10, 10) })
    local busy = true
    Gas.env.busy = function() return busy end
    local step, out = Gas.job(nil)
    local routeSteps, routeDone = 0, false
    Work.now("gas", step)
    Work.now("route", function()
        routeSteps = routeSteps + 1
        if routeSteps >= 5 then busy = false return true end
        return false
    end, function() routeDone = true end)
    for _ = 1, 100 do Work.tick(3, 1) end
    eq(routeDone, true, "the route's job ran to its end behind the lookup") eq(routeSteps, 5)
    eq(#Work.front, 0, "nothing left waiting")
    eq(out.working, true) eq(select(2, Gas.publish(out, nil)), "working")
    Route.clear()
end)

test("a station far to the side does not crowd out the reachable one on the route", function()
    straight()
    Route.clear() Route.env.position = function() return 0, 0 end
    Route.goTo({ name = "Far", x = 6000, y = 0 })
    -- Eight stations 1405 off the route near its start (middles x 25 to 165, y 1405): ahead 25 to 165, the way 1430 to 1570.
    -- One 3 off at x 505: the way 508.
    local list = {}
    for i = 1, 8 do list[i] = station("side" .. i, 20 + (i - 1) * 20, 1400, 10, 10) end
    list[9] = station("good", 500, -2, 10, 10)
    setWorld(list)
    local out = run(nil, { lo = 800, est = 1000, hi = 1300 })
    eq(out.found, 9) eq(#out.list, Gas.LIMIT)
    eq(out.list[1].building.id, "good", "the one on the route is first, though 340 farther along than the nearest side one")
    near(out.list[1].ahead, 505, 1e-9) near(out.list[1].off, 3, 1e-9) near(out.list[1].way, 508, 1e-9)
    -- Straight from the vehicle at (0, 0): 505.0 is within 1300; by the route 508 is within the least, 800: not flagged.
    eq(out.list[1].past, nil)
    eq(out.list[2].building.id, "side1") near(out.list[2].way, 25 + 1405, 1e-9)
    Route.clear()
end)

test("on a route that comes back past a station, it is not called out of reach by the length of the route", function()
    straight()
    -- Out 2000 and back: (0,0) to (0,2000), across to (3,2000), and back down to (3,-500). The station's middle is (0,-100),
    -- 100 from the vehicle at (0, 0) in a straight line and 3 off the last part, 4103 along the route (2000 + 3 + 2100).
    Gas.env.lineStepper = stepperOf({ 0, 0, 0, 2000, 3, 2000, 3, -500 })
    setWorld({ station("o", -5, -105, 10, 10) })
    local out = run(nil, { lo = 500, hi = 800 })
    eq(#out.list, 1) near(out.list[1].ahead, 4103, 1e-6) near(out.list[1].off, 3, 1e-9)
    -- Not "beyond the tank's whole reach": 100 straight is within 800. By the route (4106) it is past the least, 500: said so.
    eq(out.list[1].past, "low")
    eq(Gas.past(100, 4106, { lo = 500, hi = 800 }), "low")
    eq(Gas.past(900, 950, { lo = 500, hi = 800 }), "range", "a straight line past the most is past it")
    Route.clear()
end)

test("a station row keeps to the name, how far ahead and whether the tank reaches, at a length a menu can hold", function()
    local station1 = { building = { id = "x", cx = 0, cy = 0 }, ahead = 12345, off = 1499, past = "range", loaded = true, squares = 484, skipped = 132, pumps = { { level = nil } } }
    local say2 = function(k, ...) return realText("UI_KnoxAtlas_" .. k, ...) end
    local label = realText("UI_KnoxAtlas_gasRow", "Fossoil Gas Station on the Highway", Gas.aheadText(station1, say2, function(d) return string.format("%d m", d) end))
    assert(#label <= 100, "a row of " .. #label .. " characters: " .. label)
    has(label, "12345 m ahead") has(label, "beyond the tank's whole reach")
    -- What was in the one label before is now in the information rows: the off-route distance and the pumps.
    local off = realText("UI_KnoxAtlas_gasOff", "1499 m")
    has(off, "1499 m") has(Gas.pumpsText(station1, say2), "132 of 484")
end)

test("the order warning names both stops in its explanation, whatever the length of their names", function()
    Route.env.position = function() return 0, 0 end
    Route.env.driving = function() return true end
    Route.clear() Route.resetUndo()
    local first = Route.goTo({ name = "Warehouse South Distribution Centre", x = 100, y = 0 })
    local second = Route.addStop({ name = "Riverside Community Clinic and Pharmacy", x = 200, y = 0 }, "last")
    -- A route that could not be put right: the first stop has to come after the second.
    first.after = second.id
    local savedText, savedDistance, savedPlayer, savedRead = getText, Game.distance, Game.player, Dusk.env.read
    getText = realText
    Game.distance = function(d) return string.format("%d m", math.floor(d + 0.5)) end
    Game.player = function() return nil end
    Dusk.env.read = function() return nil end
    local ok, why = pcall(function()
        local view = Dock.tripView()
        local warning
        for _, row in ipairs(view.rows) do if row.icon == "map_exclamation" then warning = row end end
        assert(warning, "the order warning is shown")
        -- The title is cut to the room it has; the explanation holds the whole relationship, with both names.
        eq(warning.explain[1], "Warehouse South Distribution Centre is before Riverside Community Clinic and Pharmacy, which it has to come after")
        eq(warning.explain[2], "A locked stop is in the way. Unlock it or change the rule from the stop's menu.")
    end)
    getText, Game.distance, Game.player, Dusk.env.read = savedText, savedDistance, savedPlayer, savedRead
    Route.clear() Route.resetUndo()
    if not ok then error(why, 0) end
end)

T.finish()
