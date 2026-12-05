require "PZAPI/ModOptions"
local Tiers = require "SecondNature/Autopilot/TierTargets"
local Theme = require "SecondNature/Autopilot/Theme"

local Options = {}
local settings = PZAPI.ModOptions:getOptions("AutoMindful")
if not settings then
    settings = PZAPI.ModOptions:create("AutoMindful", Theme.brand)
    settings:addDescription("The same settings are in the Second Nature window, under Settings. Closing the window does not stop the current job.")
end

-- Each setting's wording in the window, beside its definition here, so the
-- window and Options > Mods never drift apart. {label, tip}
Options.windowText = {
    generalContextMenu = {"Always in the right-click menu", "Off: it appears under Wellness, and on your survivor while a job runs."},
    defaultWindowKey = {"Use 0 when no key is set", "Only while nothing else uses 0."},
    practiceCare = {"Practise for relief", "Use Yoga or Meditation when it is the best way to ease a need."},
    strictRecoveryTier = {"Finish its moodle tier", "Keep working toward the minimum even if the need that started it clears."},
    recoveryAway = {"Away after", "Without any input. While you are away, Autopilot does everything it can."},
    cyclePolicy = {"Training both"},
    dietGoal = {"Diet goal"},
    foodHover = {"Nutrition on food", "What hovering over food shows: what eating it does to this survivor now."},
    autocookGuard = {"Watch stoves you turn on", "With food inside, an oven or microwave you switch on is switched off once everything is cooked, before anything burns."},
    foodTooltip = {"Food tooltip", "Whose tooltip food shows: Second Nature's, with freshness, cooking times and effects, or the game's with ours under it."},
    cookTraining = {"Cooking practice", "When nobody is hungry, cooks raw food from the cupboards for Cooking XP and puts it back cold. What you carry is left alone."},
    logLevel = {"Log detail"},
    autoRejoin = {"Rejoin the last server", "Back on the main menu or the server list, joins the server you last played on with the same account (its character) after a short countdown you can cancel."},
    rejoinDelay = {"Rejoin after"},
    rejoinInterval = {"Retry every", "When a try does not connect (a server restarting), how long until the next."},
    rejoinFor = {"Keep trying for", "How long it keeps trying a server that does not answer. A kick, a ban, a wrong password or another game version stops it at once."},
    rejoinStart = {"Go past Click to Start", "Once an automatic rejoin has loaded the world, the game starts without your click. Needs LuaBuddy (a version with this)."},
    rejoinInstallMods = {"Install mod updates to rejoin", "When the server's mods changed and the game asks to download them before joining, an automatic rejoin presses Install for you."},
    rejoinAutopilot = {"Autopilot after a rejoin", "After the server went away and an automatic rejoin brought you back, Autopilot takes over if no Second Nature job was running. A job that was running carries on if Carry on after loading is on; if it cannot start yet, Autopilot stands in and hands it back as soon as it can."},
}

-- Settings with a list of choices: their entries ({label, short, help}) and
-- the chosen index, for the window's menus. PZ stores the index.
local choiceSets = {}
local function choices(id, entries, index) choiceSets[id] = {entries = entries, index = index} end
function Options.choiceEntries(id) return choiceSets[id].entries end
function Options.choiceIndex(id) return choiceSets[id].index() end
function Options.choice(id) local set = choiceSets[id]; return set.entries[set.index()] end

local general = settings:getOption("generalContextMenu") or settings:addTickBox("generalContextMenu",
    "Always show Second Nature in the world context menu", false,
    "Off: it appears under Wellness, on a yoga mat, and on your survivor while a job runs. On: it is always at the bottom of the menu.")
local windowKeyLabel = "Open Second Nature window"
local key = settings:getOption("openWindow") or settings:addKeyBind("openWindow",
    windowKeyLabel, 0,
    "Set a shortcut to open the window without starting or stopping a mode. Leave unassigned to use 0 if the default is enabled and the key is free.")
local hudKey = settings:getOption("hudKey") or settings:addKeyBind("hudKey", "Show or hide the HUD", 0,
    "A shortcut to show or hide Second Nature's on-screen HUD (the Vitals panel). Unassigned by default.")
function Options.hudKey() return tonumber(hudKey:getValue()) or 0 end
local defaultKey = settings:getOption("defaultWindowKey") or settings:addTickBox("defaultWindowKey",
    "Use 0 when the open shortcut is unassigned", true,
    "Use the number-row 0 as a fallback. Second Nature leaves the key alone if another game or mod binding uses it.")

Options.scoutingLabel = "Scout nearby for supplies"
Options.scoutingHelp = "When you need supplies, walk to a nearby source or inspect an unknown container in the building you are in (every floor its stairs reach), then return. Going outside has its own setting. Danger, manual movement or Stop cancels the trip."
local search = settings:getOption("searchNearby") or settings:addTickBox("searchNearby",
    Options.scoutingLabel, true, Options.scoutingHelp)
local guardOption = settings:getOption("autocookGuard") or settings:addTickBox("autocookGuard",
    "Watch stoves you turn on", true, "With food inside, an oven or microwave you switch on is switched off once everything is cooked, before anything burns.")
function Options.autocookGuard() return guardOption:getValue() == true end
local rejoinOption = settings:getOption("autoRejoin") or settings:addTickBox("autoRejoin",
    "Rejoin the last server", true, "On the main menu or the server list, join the server you last played on with the same account (and so its character) after a countdown you can cancel. Needs the account's password saved.")
function Options.autoRejoin() return rejoinOption:getValue() == true end
local rejoinAutopilotOption = settings:getOption("rejoinAutopilot") or settings:addTickBox("rejoinAutopilot",
    "Rejoin: Autopilot if nothing was running", true, "After the server went away and an automatic rejoin brought you back, Autopilot takes over if no Second Nature job was running. A job that was running carries on if Carry on after loading is on; if it cannot start yet, Autopilot stands in and hands it back as soon as it can.")
function Options.rejoinAutopilot() return rejoinAutopilotOption:getValue() == true end
local rejoinInstallOption = settings:getOption("rejoinInstallMods") or settings:addTickBox("rejoinInstallMods",
    "Rejoin: install the server's mod updates", true, "When the server's mods changed and the game asks to download them before joining, an automatic rejoin presses Install for you. A join you start yourself is left to you.")
function Options.rejoinInstallMods() return rejoinInstallOption:getValue() == true end
local rejoinStartOption = settings:getOption("rejoinStart") or settings:addTickBox("rejoinStart",
    "Rejoin: go past Click to Start", true, "Once an automatic rejoin has loaded the world, the game starts without waiting for your click on Click to Start. Needs LuaBuddy (a version with this); without it, the game still waits for the click. A join you start yourself is left to you.")
function Options.rejoinStart() return rejoinStartOption:getValue() == true end

-- PZ stores the combo's index. Keep this order stable.
Options.rejoinSeconds = {0, 5, 10, 15, 30, 60}
local rejoinEntries = {}
for index, seconds in ipairs(Options.rejoinSeconds) do
    rejoinEntries[index] = seconds == 0 and {label = "At once (0 seconds)", short = "At once"}
        or {label = seconds .. " seconds", short = seconds .. " s"}
end
local rejoinDelay = settings:getOption("rejoinDelay")
if not rejoinDelay then
    rejoinDelay = settings:addComboBox("rejoinDelay", "Rejoin after", "How long the main menu or server list waits before rejoining. At once: no countdown.")
    for _, entry in ipairs(rejoinEntries) do rejoinDelay:addItem(entry.label) end
    rejoinDelay:setValue(3)
end
function Options.rejoinDelayIndex()
    local index = tonumber(rejoinDelay:getValue())
    return index and Options.rejoinSeconds[index] and index or 3
end
function Options.rejoinDelayMs() return Options.rejoinSeconds[Options.rejoinDelayIndex()] * 1000 end

-- After a try that does not connect: the wait before the next, and how long to
-- keep at it (0: for ever). PZ stores the combo's index. Keep these orders stable.
Options.rejoinIntervals = {10, 30, 60, 300}
local intervalEntries = {}
for index, seconds in ipairs(Options.rejoinIntervals) do
    intervalEntries[index] = seconds < 60 and {label = seconds .. " seconds", short = seconds .. " s"}
        or {label = seconds == 60 and "1 minute" or (seconds / 60) .. " minutes", short = (seconds / 60) .. " min"}
end
local rejoinInterval = settings:getOption("rejoinInterval")
if not rejoinInterval then
    rejoinInterval = settings:addComboBox("rejoinInterval", "Rejoin: retry every", "When a try does not connect (a server restarting), how long until the next.")
    for _, entry in ipairs(intervalEntries) do rejoinInterval:addItem(entry.label) end
    rejoinInterval:setValue(2)
end
function Options.rejoinIntervalIndex()
    local index = tonumber(rejoinInterval:getValue())
    return index and Options.rejoinIntervals[index] and index or 2
end
function Options.rejoinIntervalMs() return Options.rejoinIntervals[Options.rejoinIntervalIndex()] * 1000 end

Options.rejoinMinutes = {5, 15, 60, 0}
local forEntries = {}
for index, minutes in ipairs(Options.rejoinMinutes) do
    forEntries[index] = minutes == 0 and {label = "Forever", short = "Forever"}
        or minutes == 60 and {label = "1 hour", short = "1 hour"} or {label = minutes .. " minutes", short = minutes .. " min"}
end
local rejoinFor = settings:getOption("rejoinFor")
if not rejoinFor then
    rejoinFor = settings:addComboBox("rejoinFor", "Rejoin: keep trying for",
        "How long it keeps trying a server that does not answer. A kick, a ban, a wrong password or another game version stops it at once.")
    for _, entry in ipairs(forEntries) do rejoinFor:addItem(entry.label) end
    rejoinFor:setValue(3)
end
function Options.rejoinForIndex()
    local index = tonumber(rejoinFor:getValue())
    return index and Options.rejoinMinutes[index] and index or 3
end
-- Milliseconds, or 0 for ever.
function Options.rejoinForMs() return Options.rejoinMinutes[Options.rejoinForIndex()] * 60000 end
function Options.rejoinForLabel() return forEntries[Options.rejoinForIndex()].label end
local practice = settings:getOption("practiceCare") or settings:addTickBox("practiceCare",
    "Use Yoga or Meditation for relief when useful", true,
    "When a suitable practice is likely to help, take a bounded care break without using up a training turn. Food, water, medicine and ready reading still take priority.")
local strictRecovery = settings:getOption("strictRecoveryTier") or settings:addTickBox("strictRecoveryTier",
    "Autopilot: strict tier targets", false,
    "Once Autopilot starts a useful practice, keep its minimum tier pending even if that need clears. Your actions, urgent needs, and native requirements still take priority. Building Mindfulness ahead of need, when idle, has its own switch.")
local radius = settings:getOption("searchRadius") or settings:addSlider("searchRadius",
    "Nearby search radius (tiles)", 2, 30, 1, 10,
    "Search distance from the original training spot for each care trip. Default: 10 tiles. The route itself may be longer.")

-- How far work that roams (hauling logs, nets, trap rounds) may go from its origin, horizontally: 30 by default, which lets
-- Foraging space its spots the 20 tiles that pay most (plan 4.9).
Options.roamDistances = {10, 20, 30, 50, 75}
Options.roamEntries = {}
for index, tiles in ipairs(Options.roamDistances) do
    Options.roamEntries[index] = {label = tiles .. " tiles", short = tiles .. " tiles"}
end
local roam = settings:getOption("roamDistance")
if not roam then
    roam = settings:addComboBox("roamDistance", "Roaming: wander distance",
        "How far work that roams (hauling logs, fishing nets, trap rounds, crops, animal care) may go from its origin: where the plan starts, or the square you chose with Set roaming origin here. Default: 30 tiles.")
    for _, entry in ipairs(Options.roamEntries) do roam:addItem(entry.label) end
    roam:setValue(3)
end
function Options.roamIndex()
    local index = tonumber(roam:getValue())
    return index and Options.roamDistances[index] and index or 3
end
function Options.roamDistance() return Options.roamDistances[Options.roamIndex()] end
choices("roamDistance", Options.roamEntries, Options.roamIndex)
Options.windowText.roamDistance = {"Wander distance", "How far hauling logs, fishing nets, trap rounds, crops and animal care may go from the roaming origin."}

-- First Aid practice (plan 5.2): each off until the player turns it on.
local bandagePractice = settings:getOption("firstAidBandage") or settings:addTickBox("firstAidBandage",
    "First Aid: bandage healthy body parts for XP", false,
    "First Aid practice puts a spare bandage or rag on each healthy body part the game still pays XP for (5 XP, once a part until a wound there heals) and takes it off again; it comes back clean. Favourites and the last five of a kind are kept.")
local glassLoop = settings:getOption("firstAidGlass") or settings:addTickBox("firstAidGlass",
    "First Aid: glass loop (only while you are at the controls)", false,
    "First Aid practice takes your socks and shoes off, stands on broken glass and takes the glass out of your feet with tweezers (15 XP each time) until health reaches the stop below, danger, an infection or the next First Aid book; then it steps off, puts them back on and patches the wounds. It hurts your survivor on purpose.")
Options.windowText.firstAidBandage = {"First Aid: practise bandaging", "A spare bandage or rag on each healthy body part the game still pays XP for, then off again. Off until you turn it on."}
Options.windowText.firstAidGlass = {"First Aid: glass loop", "Stands barefoot on broken glass and takes the glass out of your feet with tweezers, then patches the wounds. Only while you are at the controls. It hurts your survivor on purpose."}
function Options.bandagePractice() return bandagePractice:getValue() == true end
function Options.glassLoop() return glassLoop:getValue() == true end
Options.glassHealths = {90, 80, 70, 60}
Options.glassEntries = {}
for index, health in ipairs(Options.glassHealths) do
    Options.glassEntries[index] = {label = "Health " .. health, short = tostring(health)}
end
local glassHealth = settings:getOption("firstAidGlassHealth")
if not glassHealth then
    glassHealth = settings:addComboBox("firstAidGlassHealth", "First Aid: glass loop stops at health",
        "The glass loop steps off and patches up once overall health is down to this. A new round starts only 10 above it. Default: 80.")
    for _, entry in ipairs(Options.glassEntries) do glassHealth:addItem(entry.label) end
    glassHealth:setValue(2)
end
function Options.glassHealthIndex()
    local index = tonumber(glassHealth:getValue())
    return index and Options.glassHealths[index] and index or 2
end
function Options.glassHealth() return Options.glassHealths[Options.glassHealthIndex()] end
choices("firstAidGlassHealth", Options.glassEntries, Options.glassHealthIndex)
Options.windowText.firstAidGlassHealth = {"Glass loop stops at health", "Overall health at which the glass loop steps off and patches up. A new round starts only 10 above it."}

-- Station crafts (release 11): the fuel they may burn, charcoal and fire starters, kept above this many of a kind (favourites never).
Options.fuelEntries = {}
Options.fuelEntries[1] = {keep = 5, label = "Spare fuel only: keep the last 5", short = "Keep 5", help = "Station crafts burn charcoal and use fire starters only beyond the last five of a kind, never a favourite. Default."}
Options.fuelEntries[2] = {keep = 10, label = "Keep the last 10", short = "Keep 10", help = "Station crafts burn fuel only beyond the last ten of a kind, never a favourite."}
Options.fuelEntries[3] = {keep = 20, label = "Keep the last 20", short = "Keep 20", help = "Station crafts burn fuel only beyond the last twenty of a kind, never a favourite."}
Options.fuelEntries[4] = {label = "Burn no fuel", short = "None", help = "No craft that burns charcoal or uses a fire starter is made."}
local fuel = settings:getOption("stationFuel")
if not fuel then
    fuel = settings:addComboBox("stationFuel", "Fuel for station crafts",
        "How much charcoal and how many fire starters station crafts (Smithing, Glassmaking and the like) may use. Default: only beyond the last five of a kind, never a favourite.")
    for _, entry in ipairs(Options.fuelEntries) do fuel:addItem(entry.label) end
    fuel:setValue(1)
end
function Options.fuelIndex()
    local index = tonumber(fuel:getValue())
    return index and Options.fuelEntries[index] and index or 1
end
-- How many of a fuel kind a craft must leave, or nil when no fuel is to be burnt.
function Options.fuelKeep() return Options.fuelEntries[Options.fuelIndex()].keep end
choices("stationFuel", Options.fuelEntries, Options.fuelIndex)
Options.windowText.stationFuel = {"Fuel for station crafts", "Charcoal and fire starters that Smithing, Glassmaking and other station crafts may use: only beyond the last five by default."}

-- Crafting loops and their lead-ins use up only material (metal, scrap, cloth, planks) and what they made themselves: never a tool some
-- recipe keeps, a container, cookware, clothing, a weapon, food or a keepsake (a gold cup, a coin), unless this is on.
local keepsakes = settings:getOption("craftKeepsakes") or settings:addTickBox("craftKeepsakes",
    "Crafting loops may use up tools, containers and keepsakes", false,
    "Off: a loop works from material only (metal, scrap, cloth, planks) and what it made itself. On: it may also use up tools, bags, cookware, clothing, weapons, gold cups and the like, beyond the last five and never a favourite.")
Options.windowText.craftKeepsakes = {"Loops may use up keepsakes", "Off: crafting loops work from material only (metal, scrap, cloth, planks) and what they made themselves. On: they may also use up tools, bags, cookware, clothing, weapons and keepsakes, beyond the last five and never a favourite."}
function Options.craftKeepsakes() return keepsakes:getValue() == true end

-- Mechanics (plan R10, 0.32.0): the lowest chance of success it takes a part on at, and what it does with a part that is at 0%.
-- What a failure does, from ISUninstallVehiclePart:complete and ISInstallVehiclePart:complete (B42.22.2): no injury; a failed
-- removal leaves the part on and takes 5 to 9 condition off it; a failed refit leaves the part in the inventory and, as often as
-- the chance to fail, takes 5 to 9 condition off it; each failure pays 1 Mechanics XP and does not count as worked.
Options.chances = {100, 90, 75, 50, 25}
Options.chanceEntries = {}
for index, chance in ipairs(Options.chances) do
    -- (Options > Mods passes its texts through getText, a format string: no percent signs there, so `item` says it in words.)
    Options.chanceEntries[index] = {label = chance .. "%" .. (chance == 100 and ": never fails" or ""), short = chance .. "%",
        item = chance .. " percent" .. (chance == 100 and " (never fails)" or "")}
end
Options.chanceHelp = "The lowest chance of success at which Mechanics takes a part off and puts it back. Default 100 percent: nothing fails. Below that, "
    .. "a failed removal leaves the part on the car and takes 5 to 9 condition off it; a failed refit leaves the part in your inventory, "
    .. "sometimes takes 5 to 9 condition off it, and is tried again until the part is back on. A failure pays 1 Mechanics XP. It never injures you."
local minChance = settings:getOption("mechanicsMinChance")
if not minChance then
    minChance = settings:addComboBox("mechanicsMinChance", "Mechanics: lowest chance of success", Options.chanceHelp)
    for _, entry in ipairs(Options.chanceEntries) do minChance:addItem(entry.item) end
    minChance:setValue(1)
end
function Options.chanceIndex()
    local index = tonumber(minChance:getValue())
    return index and Options.chances[index] and index or 1
end
function Options.minChance() return Options.chances[Options.chanceIndex()] end
choices("mechanicsMinChance", Options.chanceEntries, Options.chanceIndex)
Options.windowText.mechanicsMinChance = {"Mechanics: lowest chance", Options.chanceHelp}
local keepBroken = settings:getOption("mechanicsKeepBroken") or settings:addTickBox("mechanicsKeepBroken",
    "Mechanics: leave fully broken parts on", true,
    "A fully broken hood, trunk lid or trunk (condition 0) is repaired by the game only while it is on the car; off the car it cannot be repaired. Mechanics leaves such parts on.")
local repairFirst = settings:getOption("mechanicsRepairFirst") or settings:addTickBox("mechanicsRepairFirst",
    "Mechanics: repair a fully broken part once first", false,
    "Instead of leaving a fully broken hood, trunk lid or trunk alone, repair it once with the game's own repair (sheet metal and screws, or welding) when your levels allow and the supplies are spare, then work it.")
Options.windowText.mechanicsKeepBroken = {"Mechanics: leave broken parts on", "A fully broken hood, trunk lid or trunk can be repaired only while it is on the car, so Mechanics leaves it on."}
Options.windowText.mechanicsRepairFirst = {"Mechanics: repair it once first", "When your levels allow and the supplies are spare (beyond the last five), repairs such a part once with the game's own repair, then works it."}
function Options.keepBroken() return keepBroken:getValue() == true end
function Options.repairFirst() return repairFirst:getValue() == true end

-- Where indoors a trip may look (Places.lua). Outdoors the radius above applies. Sensible
-- defaults: the whole building the survivor stands in, every stair-connected floor.
Options.scopeEntries = {
    {id = "building", label = "Whole building", short = "Building",
        help = "Every room joined to this one by doors, openings and stairs, on every floor the stairs reach (a locked, barricaded or sealed inside door is a wall)."},
    {id = "floor", label = "This floor", short = "Floor", help = "Only the rooms of this place on the floor you are on."},
    {id = "room", label = "This room", short = "Room", help = "Only this room, and the rooms open to it with no wall between."},
}
local scope = settings:getOption("searchScope")
if not scope then
    scope = settings:addComboBox("searchScope", "Indoors, search",
        "Where a supply trip looks when you are inside a building. Default: the whole building, floor by floor. Outdoors the search radius applies. Other buildings are searched only with Also search nearby buildings.")
    for _, entry in ipairs(Options.scopeEntries) do scope:addItem(entry.label) end
    scope:setValue(1)
end
function Options.scopeIndex()
    local index = tonumber(scope:getValue())
    return index and Options.scopeEntries[index] and index or 1
end
function Options.searchScope() return Options.scopeEntries[Options.scopeIndex()].id end
choices("searchScope", Options.scopeEntries, Options.scopeIndex)

-- Floors above and below the survivor's that a building search may reach; no limit by default.
Options.floorLimits = {false, 0, 1, 2, 3, 5}
local function floorLimit(id, label, help)
    local option = settings:getOption(id)
    local entries = {}
    for index, limit in ipairs(Options.floorLimits) do
        entries[index] = {label = limit == false and "No limit" or limit == 0 and "None" or limit == 1 and "1 floor" or limit .. " floors",
            short = limit == false and "No limit" or tostring(limit)}
    end
    if not option then
        option = settings:addComboBox(id, label, help)
        for _, entry in ipairs(entries) do option:addItem(entry.label) end
        option:setValue(1)
    end
    local function index()
        local value = tonumber(option:getValue())
        return value and Options.floorLimits[value] ~= nil and value or 1
    end
    choices(id, entries, index)
    return function() local limit = Options.floorLimits[index()]; return limit ~= false and limit or nil end
end
Options.searchFloorsUp = floorLimit("searchFloorsUp", "Indoors, floors up to search",
    "How many floors above yours a building search reaches. Default: no limit (a research base, all of it).")
Options.searchFloorsDown = floorLimit("searchFloorsDown", "Indoors, floors down to search",
    "How many floors below yours (basements) a building search reaches. Default: no limit.")
-- Search area: a room or vehicle that touches the circle counts whole (default), or only the exact
-- tiles inside it. The radius bounds where targets are, not the route to them.
Options.areaEntries = {
    {id = "rooms", label = "Whole rooms and vehicles", short = "Whole rooms",
        help = "A room or vehicle that has any tile inside the circle counts, and all of it is searched."},
    {id = "tiles", label = "Exact tiles", short = "Exact tiles", help = "Only containers on tiles inside the circle."},
}
local area = settings:getOption("searchArea")
if not area then
    area = settings:addComboBox("searchArea", "Search area",
        "Whole rooms and vehicles: anything that touches the search radius is searched whole. Exact tiles: only what is inside it. The route to a target may run up to twice the radius.")
    for _, entry in ipairs(Options.areaEntries) do area:addItem(entry.label) end
    area:setValue(1)
end
function Options.areaIndex()
    local index = tonumber(area:getValue())
    return index and Options.areaEntries[index] and index or 1
end
function Options.searchArea() return Options.areaEntries[Options.areaIndex()].id end
choices("searchArea", Options.areaEntries, Options.areaIndex)

-- Going outside (Outdoors.lua). Sensible defaults: only when it is quiet, crouched near zombies.
Options.outdoorEntries = {
    {id = "quiet", label = "Only when it is quiet", short = "When quiet",
        help = "No zombie seen or heard nearby for a while, and nothing in view. While you are away: two minutes (three for cars and other buildings), and good light. While you are here: 30 seconds (three minutes for cars and other buildings). A survivor dying of thirst or hunger may step into the yard as soon as nothing is in view."},
    {id = "never", label = "Never", short = "Never", help = "Stay inside. Only what is in the building is searched, and the yard is left alone."},
    {id = "always", label = "Always", short = "Always",
        help = "Go out whenever nothing is in view and it is not too dark (while you are away). Never while zombies are after the survivor."},
}
local outdoor = settings:getOption("outdoorTrips")
if not outdoor then
    outdoor = settings:addComboBox("outdoorTrips", "Outdoor trips",
        "Whether a supply trip may go outside: to a car beside the building, a rain collector, a shed or another building. Default: only when it is quiet.")
    for _, entry in ipairs(Options.outdoorEntries) do outdoor:addItem(entry.label) end
    outdoor:setValue(1)
end
function Options.outdoorIndex()
    local index = tonumber(outdoor:getValue())
    return index and Options.outdoorEntries[index] and index or 1
end
function Options.outdoorTrips() return Options.outdoorEntries[Options.outdoorIndex()].id end
choices("outdoorTrips", Options.outdoorEntries, Options.outdoorIndex)
local quietly = settings:getOption("moveQuietly") or settings:addTickBox("moveQuietly",
    "Move quietly near zombies", true,
    "Walk crouched whenever a zombie is in view or close, indoors too. Trips outside always walk crouched.")
function Options.moveQuietly() return quietly:getValue() == true end
local vehicleReach = settings:getOption("vehicleDistance") or settings:addSlider("vehicleDistance",
    "Vehicles outside: tiles from the doors", 0, 30, 1, 10,
    "From inside a building, cars within this many tiles of its doors are searched, when outdoor trips are allowed and it is quiet. 0 leaves them alone.")
function Options.vehicleDistance()
    return math.max(0, math.min(30, math.floor(tonumber(vehicleReach:getValue()) or 10)))
end
local buildings = settings:getOption("searchBuildings") or settings:addTickBox("searchBuildings",
    "Also search nearby buildings", false,
    "Off: only the building the survivor is in. On: other buildings near its doors are searched too, by the same rules, by going outside (so only when outdoor trips are allowed and it is quiet).")
function Options.searchBuildings() return buildings:getValue() == true end
local buildingReach = settings:getOption("buildingDistance") or settings:addSlider("buildingDistance",
    "Nearby buildings: tiles from the doors", 2, 40, 1, 15,
    "How far from this building's doors another building may be and still be searched.")
function Options.buildingDistance()
    return math.max(2, math.min(40, math.floor(tonumber(buildingReach:getValue()) or 15)))
end
Options.windowText.searchArea = {"Search area", "Whole rooms and vehicles that touch the radius, or only the exact tiles inside it."}
Options.windowText.outdoorTrips = {"Outdoor trips", "Whether a supply trip may go outside: never, only when it is quiet, or always."}
Options.windowText.moveQuietly = {"Move quietly near zombies", "Walk crouched whenever a zombie is in view or close, indoors too."}
Options.windowText.vehicleDistance = {"Vehicles outside", "Tiles from the building's doors within which cars are searched."}
Options.windowText.searchBuildings = {"Also search nearby buildings", "Other buildings near this one's doors, by going outside."}
Options.windowText.buildingDistance = {"Nearby buildings within", "Tiles from this building's doors."}
Options.windowText.searchScope = {"Indoors, search", "Whole building, this floor or this room. Outdoors the radius applies."}
Options.windowText.searchFloorsUp = {"Floors up", "How many floors above yours an indoor search reaches."}
Options.windowText.searchFloorsDown = {"Floors down", "How many floors below yours an indoor search reaches."}

-- Recovery's own switches. Every one is safe to leave on; each is here because
-- someone will want the survivor to behave differently.
-- Mod Options saves the index. Slot 2 was the old default; keep the other saved delays.
Options.awayMinutes = {1, 0.25, 5, 10, 3}
local awayEntries = {}
for index, minutes in ipairs(Options.awayMinutes) do
    awayEntries[index] = {label = minutes < 1 and "15 seconds" or minutes == 1 and "1 minute" or minutes .. " minutes",
        short = minutes < 1 and "15 sec" or minutes .. " min"}
end
local away = settings:getOption("recoveryAway")
if not away then
    away = settings:addComboBox("recoveryAway", "Autopilot: counts you as away after",
        "While you are away, Autopilot also walks for small needs, sleeps in bed, fills bottles and warns you out loud.")
    for _, entry in ipairs(awayEntries) do away:addItem(entry.label) end
    away:setValue(2)
end

function Options.awayIndex()
    local index = tonumber(away:getValue())
    return index and Options.awayMinutes[index] and index or 2
end

function Options.awayLabel() return awayEntries[Options.awayIndex()].label end
function Options.awayMs() return Options.awayMinutes[Options.awayIndex()] * 60000 end
choices("recoveryAway", awayEntries, Options.awayIndex)

-- What happens when zombies come while you are away (Shelter.lua). PZ stores the index. Keep this order stable.
Options.dangerAwayEntries = {
    {id = "logoff", label = "Log off", short = "Log off",
        help = "Away, with zombies close, the survivor leaves the game safely (single player: saves and quits; a server: disconnects, so the character is out of the world). A note is shown when you load again, and a rejoin waits for you."},
    {id = "hide", label = "Hide first, then log off", short = "Hide, then log off",
        help = "When zombies are only in view and the work is outdoors or on the move, it first shuts itself in a room with a door if that looks safe; if they come close, it logs off."},
    {id = "still", label = "Keep still only", short = "Keep still only",
        help = "Never logs off. Away, it keeps still when zombies come; work that is outdoors or on the move pauses while you are away."},
}
local dangerAway = settings:getOption("dangerAway")
if not dangerAway then
    dangerAway = settings:addComboBox("dangerAway", "If zombies come while you are away",
        "Log off (default), hide first and then log off, or only keep still. A present player is never logged off: it pauses and warns, and when it is unsure you are there it counts down first.")
    for _, entry in ipairs(Options.dangerAwayEntries) do dangerAway:addItem(entry.label) end
    dangerAway:setValue(1)
end
function Options.dangerAwayIndex()
    local index = tonumber(dangerAway:getValue())
    return index and Options.dangerAwayEntries[index] and index or 1
end
function Options.dangerAway() return Options.dangerAwayEntries[Options.dangerAwayIndex()].id end
choices("dangerAway", Options.dangerAwayEntries, Options.dangerAwayIndex)
Options.windowText.dangerAway = {"If zombies come while away", "Log off, hide first and then log off, or only keep still."}

local recoveryTicks = {}
-- {id, Options > Mods label, its help, window label, window tip}
for _, row in ipairs({
    {"recoveryFirstAid", "First aid", "Stops bleeding, then pulls glass and bullets, disinfects, stitches, splints and dresses wounds with what is carried or nearby, and puts borrowed supplies back. Also during training.",
        "First aid", "Stops bleeding, then pulls glass and bullets, disinfects, stitches, splints and dresses wounds with what is carried or nearby, and puts borrowed supplies back. Also during training."},
    {"recoveryBetween", "Autopilot: eat and drink between your actions", "While you or another mod keep the action queue busy, a carried bite or sip goes between two actions.",
        "Eat and drink between actions", "While you or another mod keep the queue busy, a carried bite or sip goes between two actions."},
    {"recoveryRefill", "Autopilot: keep carried bottles full", "Refills the bottles, canteens and water bags you carry, wear or hang on a belt (not ones inside a bag) at clean water. The game drinks from them by itself.",
        "Keep carried bottles full", "The game drinks from carried bottles by itself, so a full one keeps the survivor going when nothing else works."},
    {"recoveryTakeover", "Autopilot: interrupt work for needs while away", "After you step away, Autopilot can stop queued work for food, drink or relief it can actually start. An open map or menu does not hold up care while the world is running. It yields to your input and lets eating, drinking and treatment in progress finish.",
        "Interrupt work for needs while away", "Autopilot can interrupt queued work for food, drink or relief while you are away, even with a menu or map open."},
    {"recoveryBeds", "Autopilot: sleep in a bed when one is near", "Walks to a bed within the search radius and back afterwards. Off: sleeps on the spot.",
        "Sleep in a nearby bed", "Walks there and back. Off: sleeps on the spot."},
    {"recoveryLastResort", "Autopilot: drink unsafe water rather than die", "Only after a minute of Dying of Thirst with nothing clean left. It will make the survivor ill.",
        "Unsafe water rather than death", "Only after a minute of Dying of Thirst with nothing clean left."},
    {"recoverySound", "Autopilot: sound when it needs you", "Heard only by you, not by zombies.",
        "Sound when it needs you", "Heard only by you, not by zombies."},
    {"recoveryResume", "Carry on after loading", "The job you left running (Autopilot, training, practice or a tier) starts again when you are back in, also after a rejoin.",
        "Carry on after loading", "The job you left running (Autopilot, training, practice or a tier) starts again when you are back in."},
    {"trainRest", "Plans: meditate while exercise recovers", "In a plan with Fitness or Strength, when Endurance has run out and nothing else in the plan can run, meditates (it costs no Endurance and sitting recovers it faster). Needs Lifestyle: Hobbies and Meditation below level 10.",
        "Meditate while exercise recovers", "When Fitness or Strength wait for Endurance and nothing else in the plan can run, meditates until it is back. Needs Lifestyle and Meditation below 10."},
    {"trainChain", "Plans: train other crafts with what a craft makes", "In a plan with a crafting skill, when nothing in the plan can run, another crafting skill uses what the plan made (planks for Carving, handles for Knapping) and the spare things you carry. It never fetches more.",
        "Train other crafts with what a craft makes", "When nothing in the plan can run, another crafting skill uses what the plan made and what you can spare. It never fetches more."},
    {"recoveryCook", "Autopilot: cook raw food on a stove", "When only raw food is left, cooks it on a powered stove nearby, takes it out once cooked and turns the stove off.",
        "Cook raw food on a stove", "When only raw food is left, cooks it on a powered stove nearby, takes it out once cooked and turns the stove off."},
    {"recoverySoup", "Autopilot: make dishes from recipes", "Soups, stews, stir fries, salads, sandwiches, burgers, pies, pasta and every other recipe the game has, from a base nearby (a pot of water, a pan, a bowl, bread) and the best ingredients for it.",
        "Make dishes from recipes", "Soups, stews, stir fries, salads, sandwiches, pies and every other recipe the game has, from what is nearby."},
    {"recoveryRotten", "Autopilot: use rotten food in recipes from Cooking 7", "The game takes rotten ingredients from Cooking 7, at a tenth to a twentieth of their value. Off: never.",
        "Rotten food in recipes from Cooking 7", "The game's own rule: a sliver of its value, and only from Cooking 7."},
}) do
    recoveryTicks[row[1]] = settings:getOption(row[1]) or settings:addTickBox(row[1], row[2], true, row[3])
    Options.windowText[row[1]] = {row[4], row[5]}
end
-- The window lists Autopilot's switches in this order.
Options.autopilotToggles = {"recoveryFirstAid", "recoveryBetween", "recoveryRefill", "recoveryCook", "recoverySoup", "recoveryRotten", "recoveryBeds",
    "recoveryLastResort", "recoverySound", "recoveryResume", "recoveryTakeover", "strictRecoveryTier", "trainRest", "trainChain"}
local function ticked(id) return function() return recoveryTicks[id]:getValue() == true end end
Options.firstAid = ticked("recoveryFirstAid")
Options.careBetween, Options.refill, Options.useBeds = ticked("recoveryBetween"), ticked("recoveryRefill"), ticked("recoveryBeds")
Options.lastResort, Options.alertSound, Options.resumeRecovery = ticked("recoveryLastResort"), ticked("recoverySound"), ticked("recoveryResume")
Options.cookMeals, Options.makeSoup = ticked("recoveryCook"), ticked("recoverySoup")
Options.takeOver = ticked("recoveryTakeover")
Options.rottenRecipes = ticked("recoveryRotten")
Options.restMeditation = ticked("trainRest")
Options.chainedTraining = ticked("trainChain")

-- What Autopilot does once every need is met and nobody has touched the
-- controls for a while. Each is on by default and gives way to any need,
-- danger or input.
local idleTicks = {}
for _, row in ipairs({
    {"idlePrepare", "Autopilot when idle: build Mindfulness ahead of need", "With Lifestyle: Hobbies, meditates until the Relief tier's Mindfulness is active, so stress, panic, pain and hunger are eased before they build up, and renews it after it lapses. Needs Use Yoga or Meditation for relief.",
        "Build Mindfulness ahead of need", "Meditates up to the Relief tier's Mindfulness, so it is already active when stress, panic, pain or hunger come. Needs Use Yoga or Meditation for relief."},
    {"idleStudy", "Autopilot when idle: read skill books", "Reads unfinished skill books it carries or can reach without walking, for skills at the book's levels, and puts borrowed books back.",
        "Read skill books", "Unfinished skill books for skills at the book's levels, carried or within reach. Borrowed books go back."},
    {"idleBooks", "Autopilot when idle: read for skills you have been training", "While you are away, walks to a skill book it knows of for a skill that gained XP in the last 24 game hours, and reads it where it lies. Needs Read skill books and walking to supplies.",
        "Read for skills you train", "While you are away, walks to a book it knows of for a skill that gained XP in the last day. Needs Read skill books and walking to supplies."},
    {"idleStock", "Autopilot when idle: eat and drink before night", "Once each evening (19:00 to 05:00) eats and drinks what is at hand, so the night starts full.",
        "Eat and drink before night", "Once each evening, from what is at hand, so the night starts full."},
    {"idleBottles", "Autopilot when idle: fill carried bottles at nearby water", "While you are away, walks to known clean water within the search radius when a carried bottle has room for half a litre, or is half empty. Needs Keep carried bottles full and walking to supplies.",
        "Fill bottles at nearby water", "While you are away, when a carried bottle has room for half a litre. Needs Keep carried bottles full and walking to supplies."},
}) do
    idleTicks[row[1]] = settings:getOption(row[1]) or settings:addTickBox(row[1], row[2], true, row[3])
    Options.windowText[row[1]] = {row[4], row[5]}
end
Options.idleToggles = {"idleStock", "idlePrepare", "idleBottles", "idleStudy", "idleBooks"}
local function idleTicked(id) return function() return idleTicks[id]:getValue() == true end end
Options.idlePrepare, Options.idleStudy = idleTicked("idlePrepare"), idleTicked("idleStudy")
Options.idleStock, Options.idleBottles = idleTicked("idleStock"), idleTicked("idleBottles")
Options.idleBooks = idleTicked("idleBooks")

-- PZ stores the combo's index. Keep this order stable.
local practiceChoices = {
    {id="spoiling", label="Cook food that would spoil", short="Spoiling food", help="Raw food that would spoil within three days."},
    {id="all", label="Cook all spare raw food", short="All spare food", help="Any raw food in the cupboards, to level Cooking faster."},
    {id="off", label="Off", help="Cooks only when the survivor is hungry."},
}
local practiceOption = settings:getOption("cookTraining")
if not practiceOption then
    practiceOption = settings:addComboBox("cookTraining", "Autopilot: cooking practice",
        "When nobody is hungry, cooks raw food from the cupboards for Cooking XP and puts it back cold.")
    for _, entry in ipairs(practiceChoices) do practiceOption:addItem(entry.label) end
    practiceOption:setValue(1)
end
function Options.cookTrainingIndex()
    local index = tonumber(practiceOption:getValue())
    return index and practiceChoices[index] and index or 1
end
function Options.cookTraining() return practiceChoices[Options.cookTrainingIndex()].id end
choices("cookTraining", practiceChoices, Options.cookTrainingIndex)

-- PZ stores the stock combo's selected index. Keep this order stable.
local cycles = {
    {id="alternate", label="Alternate", help="Switch after a completed native practice. A temporarily blocked skill retains its turn."},
    {id="lowest", label="Lowest progress first", help="Choose the lower skill level, including progress toward its next level."},
    {id="closest", label="Closest to level 10 first", help="Focus on the skill closest to level 10."},
}
Options.cycleLabel = "Train Both cycling"
Options.cycleHelp = "Choose how Train Both decides which skill is next. A change applies at the next safe decision, not during a normal practice."

local cycle = settings:getOption("cyclePolicy")
if not cycle then
    cycle = settings:addComboBox("cyclePolicy", Options.cycleLabel, Options.cycleHelp)
    for _, entry in ipairs(cycles) do cycle:addItem(entry.label) end
end

-- PZ stores the combo's index. Keep this order stable.
local diets = {
    {id="auto", label="Auto: keep a healthy weight", help="Prefers calorie-dense food while underweight (75 kg or less) and lighter food while overweight (85 kg or more), as the game's own weight bands; otherwise balanced. Autopilot also eats, and cooks, when calories fall short of that goal, even if not hungry: below the healthy band, to gain; inside it, to avoid losing weight."},
    {id="balanced", label="Balanced", help="No preference beyond what the need calls for."},
    {id="protein", label="High protein", help="Prefers protein-rich food when choices are close."},
    {id="more", label="More calories (gain weight)", help="Prefers calorie-dense food when choices are close. Autopilot also eats, and cooks, when calories fall below what gaining weight needs, even if not hungry, as long as the survivor can still eat."},
    {id="fewer", label="Fewer calories (lose weight)", help="Prefers lighter food when choices are close. The survivor may eat a little more often. Never eats extra for the goal."},
    {id="lowcarb", label="Low carb", help="Prefers food with fewer carbohydrates when choices are close."},
    {id="lowfat", label="Low fat", help="Prefers food with less fat when choices are close."},
}
local diet = settings:getOption("dietGoal")
if not diet then
    diet = settings:addComboBox("dietGoal", "Diet goal", "What Autopilot and the kitchen prefer when several foods would do.")
    for _, entry in ipairs(diets) do diet:addItem(entry.label) end
    diet:setValue(1)
end
function Options.dietIndex()
    local index = tonumber(diet:getValue())
    return index and diets[index] and index or 1
end
choices("dietGoal", diets, Options.dietIndex)
function Options.dietGoal() return diets[Options.dietIndex()].id end

-- PZ stores the combo's index. Keep this order stable.
local hovers = {
    {id="always", label="Always", help="Calories, macros and what eating it would change, for any food."},
    {id="label", label="When the label can be read", help="As the game shows nutrition: packaged food you can read, or with the Nutritionist trait."},
    {id="off", label="Off", help="Food tooltips stay as the game and other mods make them."},
}
local hover = settings:getOption("foodHover")
if not hover then
    hover = settings:addComboBox("foodHover", "Nutrition on food tooltips", "What hovering over food shows about eating it.")
    for _, entry in ipairs(hovers) do hover:addItem(entry.label) end
    hover:setValue(1)
end
function Options.foodHoverIndex()
    local index = tonumber(hover:getValue())
    return index and hovers[index] and index or 1
end
choices("foodHover", hovers, Options.foodHoverIndex)
function Options.foodHover() return hovers[Options.foodHoverIndex()].id end

-- PZ stores the combo's index. Keep this order stable.
local tooltips = {
    {id="full", label="Second Nature's", help="In place of the game's for food: its state, when it goes stale and rots, cooking and burning times measured as it heats, what eating it does, and nutrition."},
    {id="below", label="The game's, ours under it", help="The game's tooltip (and other mods' additions) with Second Nature's nutrition part under it."},
}
local tooltip = settings:getOption("foodTooltip")
if not tooltip then
    tooltip = settings:addComboBox("foodTooltip", "Food tooltip", "Whose tooltip food shows.")
    for _, entry in ipairs(tooltips) do tooltip:addItem(entry.label) end
    tooltip:setValue(1)
end
function Options.foodTooltipIndex()
    local index = tonumber(tooltip:getValue())
    return index and tooltips[index] and index or 1
end
choices("foodTooltip", tooltips, Options.foodTooltipIndex)
choices("rejoinDelay", rejoinEntries, Options.rejoinDelayIndex)
choices("rejoinInterval", intervalEntries, Options.rejoinIntervalIndex)
choices("rejoinFor", forEntries, Options.rejoinForIndex)
function Options.foodTooltip() return tooltips[Options.foodTooltipIndex()].id end

function Options.cycleIndex()
    local index = tonumber(cycle:getValue())
    return index and cycles[index] and index or 1
end
choices("cyclePolicy", cycles, Options.cycleIndex)

function Options.cyclePolicy()
    return cycles[Options.cycleIndex()].id
end

local function saveSettings()
    local registry = PZAPI.ModOptions
    local unknown = registry.OtherOptions
    if not unknown or #unknown == 0 then return registry:save() end
    -- B42 reads unknown/disabled mods with BufferedReader:readLine but writes
    -- the raw records with writer:write. Keep their boundaries intact when
    -- Second Nature saves, without changing stock persistence or the registry.
    local records = {}
    for i, line in ipairs(unknown) do
        local tail = line:sub(-1)
        records[i] = (tail == "\r" or tail == "\n") and line or line .. "\r\n"
    end
    registry.OtherOptions = records
    local ok, failure = pcall(registry.save, registry)
    registry.OtherOptions = unknown
    if not ok then error(failure) end
end

-- What the log file records. Everything is the default: a problem is usually
-- noticed after it happened, and the files rotate at a fixed size.
local logEntries = {{label = "Off"}, {label = "Decisions"}, {label = "Everything"}}
Options.logLabels = {}
for index, entry in ipairs(logEntries) do Options.logLabels[index] = entry.label end
local logOption = settings:getOption("logLevel")
if not logOption then
    logOption = settings:addComboBox("logLevel", "Diagnostics log",
        "Records decisions, actions, containers and survivor state in Zomboid/Lua/AutoMindful. Up to five files of 4 MB.")
    for _, label in ipairs(Options.logLabels) do logOption:addItem(label) end
    logOption:setValue(3)
end

function Options.logLevel()
    local value = tonumber(logOption:getValue())
    return value and Options.logLabels[value] and value or 3
end

function Options.logLabel() return Options.logLabels[Options.logLevel()] end
choices("logLevel", logEntries, Options.logLevel)

local minimums = {}
local minimumHelp = "Defaults to the highest tier and uses the highest unlocked tier at or below your choice. Select No minimum to turn this off. Safety, supplies and your other actions still take priority."
for _, group in ipairs({
    {id="recovery", label="Autopilot / relief", scope="A practice must already be useful for a need. The Autopilot strict option keeps a started target even if that need clears."},
    {id="capped", label="Capped practice", scope="Regular practice turns started at the level cap, not endurance-only rest breaks."},
    {id="rotation", label="Train Both", scope="Regular Yoga and Meditation turns in Train Both, not endurance-only rest breaks."},
}) do
    local modes = {}
    minimums[group.id] = modes
    modes.group = group
    for _, spec in ipairs({
        {kind="meditation", suffix="MindfulnessTier", label="Mindfulness"},
        {kind="yoga", suffix="YogaZenTier", label="Yoga Zen"},
    }) do
        local id = group.id .. spec.suffix
        local choices = Tiers.choices(spec.kind)
        local option = settings:getOption(id)
        if not option then
            option = settings:addComboBox(id, group.label .. ": minimum " .. spec.label, group.scope .. " " .. minimumHelp)
            for _, row in ipairs(choices) do
                local label = row.tier == 0 and row.label or Tiers.providerCompatible() and row.label .. " (level " .. row.rank .. ")" or row.label
                option:addItem(label)
            end
            option:setValue(#choices)
        end
        modes[spec.kind] = {id=id, kind=spec.kind, label=spec.label, option=option, choices=choices}
    end
end

function Options.minimumTier(group, kind)
    local item = minimums[group] and minimums[group][kind]
    if not item then return 0 end
    local index = tonumber(item.option:getValue())
    local row = index and index % 1 == 0 and item.choices[index]
    return row and row.tier or 0
end

local function minimumIndex(item)
    local index = tonumber(item.option:getValue())
    return index and item.choices[index] and index or 1
end

function Options.minimumItems(group)
    local result = {}
    for _, kind in ipairs({"meditation", "yoga"}) do
        local item = minimums[group] and minimums[group][kind]
        if item then
            result[#result + 1] = {id=item.id, kind=kind, label=item.label, choices=item.choices, index=minimumIndex(item)}
        end
    end
    return result
end

local groupText = {
    recovery={label="Relief tier", help="How far a practice started for a need should go, and the Mindfulness Autopilot builds ahead of need when idle."},
    capped={label="Tier at level 10", help="How far each practice goes once its skill is maxed."},
    rotation={label="Tier in Training both", help="How far each turn goes before switching."},
}
function Options.minimumGroups()
    local result = {}
    for _, id in ipairs({"rotation", "capped", "recovery"}) do
        local names = {}
        for _, item in ipairs(Options.minimumItems(id)) do names[#names + 1] = item.choices[item.index].label end
        result[#result + 1] = {id=id, label=groupText[id].label, help=groupText[id].help, summary=table.concat(names, " / ")}
    end
    return result
end

function Options.strictRecoveryTier()
    return strictRecovery:getValue() == true
end

function Options.practiceCare()
    return practice:getValue() == true
end

function Options.searchNearby()
    return search:getValue() == true
end

function Options.setSearchNearby(enabled)
    if search:getValue() == enabled then return end
    search:setValue(enabled)
    saveSettings()
end

function Options.searchRadius()
    return math.max(2, math.min(30, math.floor(tonumber(radius:getValue()) or 10)))
end

function Options.generalMenu()
    return general:getValue() == true
end

local function occupied(code)
    local core = getCore and getCore()
    -- Core returns an opaque Java record. Compare handles only: trying to
    -- call its record accessors logs a Lua error even inside pcall.
    if core and core.getKeyBinding then
        local registered = core:getKeyBinding(code)
        local empty = core:getKeyBinding("SecondNature.UnregisteredBindingSentinel")
        if registered and registered ~= empty and registered ~= core:getKeyBinding(windowKeyLabel) then return true end
    end
    for _, entry in ipairs((MainOptions and MainOptions.keys) or keyBinding or {}) do
        local name = entry.value
        if type(name) == "string" and name ~= windowKeyLabel and name:sub(1, 1) ~= "[" then
            local primary = core and core.getKey and core:getKey(name) or entry.key
            local alternate = core and core.getAltKey and core:getAltKey(name) or entry.altCode or entry.alt
            if primary == code or alternate == code then return true end
        end
    end
    for _, group in ipairs(PZAPI.ModOptions.Data or {}) do
        for _, option in ipairs(group.data or {}) do
            if option ~= key and option.type == "keybind" and tonumber(option:getValue()) == code then return true end
        end
    end
    return false
end

function Options.bindableWindowKey(code)
    return type(code) == "number" and code >= 0 and code % 1 == 0
        and (code == 0 or (not (Keyboard and code == Keyboard.KEY_ESCAPE) and not occupied(code)))
end

function Options.windowKey()
    local chosen = tonumber(key:getValue()) or 0
    if chosen == 0 and defaultKey:getValue() == true then chosen = Keyboard and Keyboard.KEY_0 or 0 end
    return Options.bindableWindowKey(chosen) and chosen or 0
end

local function valid(option, value)
    if option.type == "tickbox" then return type(value) == "boolean" end
    if option.type == "combobox" then return type(value) == "number" and option.values[value] ~= nil end
    if option.type == "slider" then return type(value) == "number" and value >= option.min and value <= option.max end
    return option == key and Options.bindableWindowKey(value)
end

function Options.option(id) return settings:getOption(id) end

-- One place writes a setting, whichever surface it was changed on. Stock Mod
-- Options keeps its own widget in step through setValue.
function Options.set(id, value)
    local option = settings:getOption(id)
    if not option or option.isEnabled == false or option:getValue() == value or not valid(option, value) then return false end
    if option.onChange then option:onChange(value) end
    if option.onChangeApply then option:onChangeApply(value) end
    option:setValue(value)
    local element = option == key and option.element
    if element and element.btn then
        -- PZAPI updates keyCode but not the already-built button's title.
        element.shift, element.ctrl, element.alt = nil, nil, nil
        element.btn:setTitle(getKeyName(value))
    end
    settings:apply()
    saveSettings()
    return true
end

function Options.windowKeyLabel()
    local code = Options.windowKey()
    local name = code ~= 0 and getKeyName and getKeyName(code) or nil
    return name and name ~= "" and name or "None"
end

return Options
