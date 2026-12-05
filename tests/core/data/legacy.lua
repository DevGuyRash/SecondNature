-- Data/Legacy over the game's own Mod Options code (as in settings.lua) and files written by the former code (former.lua).
-- Expected values are worked by hand from the former code's behaviour and docs/data/index.md, never read back from Legacy.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local P = S.load("core/data/pzapi.lua")
local F = S.load("core/data/former.lua")
local eq, check = S.eq, S.check
-- The game's own save, as it is before Settings.register guards it (the lines of pages it does not know run together).
local function gameSave()
    local Hooks = require "SecondNature/Core/Runtime/Hooks"
    local original = Hooks.original(PZAPI.ModOptions, "save")
    original(PZAPI.ModOptions)
end
local game = S.game()
local stock = P.install(game)

local world = { name = "Save", client = false, data = { SecondNature = { world = "77" } }, age = 10, mods = {} }
function getWorld() return { getWorld = function() return world.name end } end
function isClient() return world.client end
ModData = { getOrCreate = function(name) world.data[name] = world.data[name] or {} return world.data[name] end,
    exists = function(name) return world.data[name] ~= nil end, get = function(name) return world.data[name] end }
function getServerOptions() return { getOptionByName = function() return nil end } end
function getGameTime() return { getWorldAgeHours = function() return world.age end } end
function getActivatedMods() return { contains = function(_, id) return world.mods[id] == true end } end
local nativeKeys = {}
function getCore()
    return { getKey = function(_, name) return setmetatable({}, { __tostring = function() return tostring(nativeKeys[name] or 0) end }) end,
        getGameMode = function() return "Sandbox" end }
end
local function player(user, forename, number, data)
    data = data or {}
    return {
        getUsername = function() return user end,
        getDescriptor = function() return { getForename = function() return forename end, getSurname = function() return "Doe" end } end,
        getPlayerNum = function() return number end,
        getModData = function() return data end,
        data = data,
    }
end

local function modules()
    for _, name in ipairs({ "Runtime/Clock", "Runtime/Log", "Runtime/Hooks", "Runtime/Work", "Data/Store", "Data/Owner",
            "Data/State", "Data/Settings", "Data/Legacy" }) do
        S.fresh("SecondNature/Core/" .. name)
    end
    return require "SecondNature/Core/Data/Legacy", require "SecondNature/Core/Data/Settings",
        require "SecondNature/Core/Data/Store", require "SecondNature/Core/Data/State", require "SecondNature/Core/Data/Owner"
end

-- A player's Mod Options file as the former mods wrote it: their own pages, through the game's save.
local function formerPages()
    PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
    local auto = PZAPI.ModOptions:create("AutoMindful", "Second Nature")
    auto:addTickBox("searchNearby", "n", true, "")
    auto:addTickBox("autoRejoin", "n", true, "").value = false
    auto:addSlider("searchRadius", "n", 2, 30, 1, 10, "").value = 17
    local combo = auto:addComboBox("rejoinDelay", "n", "")
    for _, label in ipairs({ "a", "b", "c", "d", "e", "f" }) do combo:addItem(label) end
    combo:setValue(5)
    local tier = auto:addComboBox("cappedYogaZenTier", "n", "")
    for _, label in ipairs({ "a", "b", "c", "d", "e" }) do tier:addItem(label) end
    tier:setValue(3)
    auto:addKeyBind("openWindow", "n", 0, "").key = 57
    local box = PZAPI.ModOptions:create("LootBox", "LootBox")
    box:addTickBox("activateClickedContainer", "n", true, "").value = false
    local zed = PZAPI.ModOptions:create("ZedWatch", "ZedWatch")
    local level = zed:addComboBox("autoLevel", "n", "")
    for _, label in ipairs({ "a", "b", "c", "d" }) do level:addItem(label) end
    level:setValue(4)
    zed:addKeyBind("toggleKey", "n", 210, "").key = 60
    local atlas = PZAPI.ModOptions:create("KnoxAtlas", "KnoxAtlas")
    local log = atlas:addComboBox("log", "n", "")
    for _, label in ipairs({ "a", "b", "c" }) do log:addItem(label) end
    log:setValue(1)
    atlas:addSlider("pins", "n", 10, 120, 10, 60, "").value = 90
    local other = PZAPI.ModOptions:create("OtherMod", "Other")
    other:addTickBox("x", "n", true, "")
    PZAPI.ModOptions:save()
    local text = game.files["ModOptions.ini"]
    PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
    return text
end

-- A Second Nature page with the options the modules declare (the modules' own schemas arrive with their slices).
local decls = {
    { id = "autopilot", title = "Autopilot", settings = {
        { id = "searchNearby", kind = "tick", default = true, label = "a" },
        { id = "autoRejoin", kind = "tick", default = true, label = "b" },
        { id = "searchRadius", kind = "slider", default = 10, range = { 2, 30, 1 }, label = "c" },
        { id = "rejoinDelay", kind = "combo", default = "10 seconds", label = "d", choices = { "At once (0 seconds)", "5 seconds",
            "10 seconds", "15 seconds", "30 seconds", "60 seconds" } },
        { id = "cappedYogaZenTier", kind = "combo", default = "4", label = "e", choices = { { name = "0", label = "No minimum" },
            { name = "1", label = "Zen I" }, { name = "2", label = "Zen II" }, { name = "3", label = "Zen III" },
            { name = "4", label = "Zen IV" } } },
        { id = "openWindow", kind = "key", default = 0, label = "f" },
    } },
    { id = "logistics", title = "Logistics", settings = {
        { id = "activateClickedContainer", kind = "tick", default = true, label = "g" },
        { id = "currentJob", kind = "key", default = 65, label = "h" },
        { id = "scrollTop", kind = "key", default = 0, label = "i" },
    } },
    { id = "defense", title = "Defense", settings = {
        { id = "autoLevel", kind = "combo", default = "Busy/sitting/idle", label = "j", choices = { "Never", "Asleep or away",
            "Busy/sitting/idle", "Any danger" } },
        { id = "toggleKey", kind = "key", default = 210, label = "k" },
    } },
    { id = "map", title = "Map", settings = {
        { id = "log", kind = "combo", default = "detailed", label = "l", choices = { "off", "normal", "detailed" } },
        { id = "pins", kind = "slider", default = 60, range = { 10, 120, 10 }, label = "m" },
    } },
}

-- 1. The snapshot is taken before the game's save can run the lines together --------------------------------------------
local Legacy, Settings, Store, State, Owner = modules()
local original = formerPages()
check(original:find("tickbox|AutoMindful|searchNearby|true\r\n", 1, true), "the former pages are in the game's format")
game.files["keysB42.ini"] = "VERSION=2\nLootBoxCurrentJob=key:65;altCode:0;shift:false;ctrl:false;alt:false\n"
    .. "LootBoxScrollTop=34/0\nJump=key:57;altCode:0;shift:false;ctrl:false;alt:false\n"
nativeKeys.LootBoxScrollBottom = 35
Settings.register(decls)
PZAPI.ModOptions:load()
eq(#PZAPI.ModOptions.OtherOptions, 12, "the game keeps the lines of the pages it does not know apart (the former and another mod's)")
Legacy.snapshot()
local snap = game.lines("SecondNature/legacy-options.txt")
eq(snap[1], "SNLO|1", "header")
eq(snap[#snap], "#end", "end marker")
local text = table.concat(snap, "\n")
check(text:find("tickbox|AutoMindful|autoRejoin|false", 1, true), "a former line is there whole")
check(text:find("combobox|ZedWatch|autoLevel|4", 1, true), "all four pages")
check(text:find("slider|KnoxAtlas|pins|90", 1, true), "all four pages")
check(not text:find("OtherMod", 1, true), "and nothing of another mod")
check(text:find("keybinding|LootBox|LootBoxCurrentJob|65", 1, true), "a key binding read from the key file")
check(text:find("keybinding|LootBox|LootBoxScrollTop|34", 1, true), "also in the older file format")
check(text:find("keybinding|LootBox|LootBoxScrollBottom|35", 1, true), "or from the game's key API when it knows it")
check(not text:find("LootBoxScrollPageUp", 1, true), "a binding that was never set is not recorded")
-- The game's save now: the former lines run together, as the real code writes them.
gameSave()
local corrupted = game.files["ModOptions.ini"]
check(not corrupted:find("tickbox|AutoMindful|searchNearby|true\r\n", 1, true), "the game's own save ran the former lines together")
-- The snapshot is read next time, not taken again from the corrupted file.
local opens = game.opens
Legacy.reset()
Legacy.snapshot()
eq(game.opens, opens, "a snapshot that is whole is not written again")
-- And a file already run together (an earlier session saved it) still gives its lines.
game.files["SecondNature/legacy-options.txt"] = nil
Legacy.reset()
Legacy.snapshot()
local again = table.concat(game.lines("SecondNature/legacy-options.txt"), "\n")
check(again:find("tickbox|AutoMindful|autoRejoin|false", 1, true) and again:find("slider|KnoxAtlas|pins|90", 1, true)
    and again:find("keybind|ZedWatch|toggleKey|60", 1, true), "lines run together are cut apart again")
check(not again:find("OtherMod", 1, true), "still nothing of another mod")

-- 2. Which former mod is enabled -----------------------------------------------------------------------------------------
eq(Legacy.conflict("autopilot"), nil, "nothing enabled")
eq(Legacy.conflict("logistics"), nil, "nothing enabled")
world.mods.AutoMindful = true
eq(Legacy.conflict("autopilot"), "AutoMindful", "the first release (mod id AutoMindful, before 0.7) installed beside this one is the former Autopilot")
world.mods.LootBox, world.mods.ZedWatch, world.mods.KnoxAtlas = true, true, true
eq(Legacy.conflict("logistics"), "LootBox", "LootBox is the former Logistics")
eq(Legacy.conflict("defense"), "ZedWatch", "ZedWatch the former Defense")
eq(Legacy.conflict("map"), "KnoxAtlas", "KnoxAtlas the former Map")
eq(Legacy.conflict("nothing"), nil, "an unknown module")
world.mods = {}

-- 3. Settings migrate when a world starts ---------------------------------------------------------------------------------
-- From here on the snapshot is the one taken above (Legacy.reset forgets only what this session read).
game.files["SecondNature/legacy-options.txt"] = nil
Legacy, Settings, Store, State, Owner = modules()
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict = {}, {}
game.files["ModOptions.ini"] = original
Settings.register(decls)
PZAPI.ModOptions:load()
Legacy.snapshot()
-- With LootBox still enabled its page is not migrated, and nothing is recorded for it.
world.mods.LootBox = true
check(Legacy.settings(), "migrated")
eq(Settings.get("autopilot.searchNearby"), true, "a value equal to the default stays")
eq(Settings.get("autopilot.autoRejoin"), false, "tick box")
eq(Settings.get("autopilot.searchRadius"), 17, "slider")
eq(Settings.get("autopilot.rejoinDelay"), "30 seconds", "combo position 5 meant 30 seconds")
eq(Settings.get("autopilot.cappedYogaZenTier"), "2", "tier choices by tier: position 3 meant tier 2")
eq(Settings.key("autopilot.openWindow"), 57, "key bind")
eq(Settings.get("defense.autoLevel"), "Any danger", "another page's combo by label")
eq(Settings.key("defense.toggleKey"), 60, "its key")
eq(Settings.get("map.log"), "off", "map combo by its former item name")
eq(Settings.get("map.pins"), 90, "map slider")
eq(Settings.get("logistics.activateClickedContainer"), true, "LootBox is still enabled: not migrated")
eq(Settings.key("logistics.currentJob"), 65, "(its key keeps the default)")
local ini = game.files["ModOptions.ini"]
check(ini:find("combobox|SecondNature|autopilot.rejoinDelay|5\r\n", 1, true), "saved to the new page by the game's own save")
check(ini:find("keybind|SecondNature|autopilot.openWindow|57\r\n", 1, true), "keys too")
local record = Store.load("legacy")
check(record["option:AutoMindful:searchRadius"] and record["option:ZedWatch:autoLevel"], "each item is on record")
eq(record["option:LootBox:activateClickedContainer"], nil, "but not the one that waits for the former mod to go")
-- The mod is removed: its page and key bindings carry over.
world.mods.LootBox = nil
check(Legacy.settings(), "again")
eq(Settings.get("logistics.activateClickedContainer"), false, "now LootBox's page is migrated")
eq(Settings.key("logistics.scrollTop"), 34, "the older key file format")
-- Nothing is copied twice: a value the player changed afterwards stays.
Settings.set("autopilot.searchRadius", 5)
Settings.set("defense.autoLevel", "Never")
Legacy.reset()
Legacy.settings()
eq(Settings.get("autopilot.searchRadius"), 5, "a changed value is not copied over again")
eq(Settings.get("defense.autoLevel"), "Never", "nor a combo")
-- Even when the player put it back to the default: the record says it was carried.
Settings.set("autopilot.searchRadius", 10)
Legacy.reset()
Legacy.settings()
eq(Settings.get("autopilot.searchRadius"), 10, "a value back at its default is not carried over a second time")
-- A value already chosen on the new page is not overwritten, even when its item is not on record.
Settings.set("map.pins", 20)
local r = Store.load("legacy")
r["option:KnoxAtlas:pins"] = nil
Store.save("legacy", r)
Legacy.reset()
Legacy.settings()
eq(Settings.get("map.pins"), 20, "a player's choice on the new page wins over the former one")
-- An interrupted copy is retried: the options file cannot be written, so nothing is recorded.
Legacy, Settings, Store, State, Owner = modules()
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict = {}, {}
game.files["ModOptions.ini"] = original
game.files["SecondNature/legacy.a.txt"], game.files["SecondNature/legacy.b.txt"] = nil, nil
Settings.register(decls)
PZAPI.ModOptions:load()
Legacy.snapshot()
game.broken = "ModOptions"
eq(Legacy.settings(), false, "the page could not be saved")
game.broken = nil
eq(Store.load("legacy"), nil, "so nothing is on record")
check(Legacy.settings(), "retried")
check(Store.load("legacy")["option:AutoMindful:searchRadius"], "recorded after the save")
-- KnoxAtlas's single player world id goes to the new world's mod data when it has none.
Legacy, Settings, Store, State, Owner = modules()
world.data = { KnoxAtlas = { world = "1234" } }
Legacy.adoptWorld()
eq(world.data.SecondNature and world.data.SecondNature.world, "1234", "the world keeps the id KnoxAtlas gave it")
eq(Owner.world(), "sp-Save-1234", "and its key is built from it")
world.data = { SecondNature = { world = "77" } }

-- 4. Files -----------------------------------------------------------------------------------------------------------------
Legacy, Settings, Store, State, Owner = modules()
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict = {}, {}
game.files["SecondNature/legacy.a.txt"], game.files["SecondNature/legacy.b.txt"] = nil, nil
F.writeRejoin("AutoMindful/rejoin.txt", { ip = "10.0.0.1", port = "16261", name = "My server", user = "ann", tries = "2", pauto = "1" })
F.writeResume("AutoMindful/resume.txt", "10.0.0.1|16261|ann|Ann Doe", "recovery", 1700000000, 12.5)
F.writeShelter("AutoMindful/shelter.txt", { who = "Ann Doe", at = "21:04", why = "zombies came close", doing = "sleeping" })
F.writeIdle("AutoMindful/idle-training.txt", { reloading = 7, aiming = 3 })
F.writeGeometry("AutoMindful/window-0.txt", { x = 40, y = -12, width = 520, height = 610, mini = true })
F.writeHud("AutoMindful/hud-1.txt", { bodyOpacity = 0.5, theme = "dark", showHud = true, settings = 2 })
check(Legacy.machine(), "machine files")
local rejoin = Store.load("autopilot/rejoin")
eq(rejoin.ip, "10.0.0.1", "rejoin: the server")
eq(rejoin.tries, "2", "values stay the strings they were")
eq(rejoin.pauto, "1", "all of them")
local resume = Store.load("autopilot/resume")
eq(resume.owner, "10.0.0.1|16261|ann|Ann Doe", "resume")
eq(resume.job, "recovery", "resume")
eq(resume.hours, "12.500", "resume hours")
eq(Store.load("autopilot/shelter").why, "zombies came close", "shelter note")
local idle = Store.load("autopilot/idle-training")
eq(idle.reloading, 7, "idle training goals are numbers")
eq(idle.aiming, 3, "idle training goals are numbers")
local geometry = Store.load("autopilot/window-0")
eq(geometry.x, 40, "window geometry")
eq(geometry.y, -12, "negative positions")
eq(geometry.width, 520, "size")
eq(geometry.mini, true, "mini")
eq(Store.load("autopilot/window-1"), nil, "a window that was never saved has no file")
local hud = Store.load("autopilot/hud-1")
eq(hud.bodyOpacity, 0.5, "hud numbers")
eq(hud.theme, "dark", "hud text")
eq(hud.showHud, true, "hud booleans")
eq(hud.settings, 2, "hud version")
check(game.files["AutoMindful/rejoin.txt"]:find("ip=10.0.0.1", 1, true), "a former file is left as it was")
-- Not twice: the new file changed, the former one did not; a second run keeps the new.
Store.save("autopilot/rejoin", { ip = "10.9.9.9" })
Legacy.reset()
check(Legacy.machine(), "again")
eq(Store.load("autopilot/rejoin").ip, "10.9.9.9", "a file the new version changed is not copied over again")
-- An interrupted copy is retried: the store cannot write.
game.files["SecondNature/legacy.a.txt"], game.files["SecondNature/legacy.b.txt"] = nil, nil
game.files["SecondNature/autopilot/shelter.a.txt"], game.files["SecondNature/autopilot/shelter.b.txt"] = nil, nil
Legacy.reset()
game.refuse = true
eq(Legacy.machine(), false, "the writes are refused")
game.refuse = nil
eq(Store.load("autopilot/shelter"), nil, "nothing was written")
check(Legacy.machine(), "tried again")
eq(Store.load("autopilot/shelter").doing, "sleeping", "and copied")
-- A copy written but not recorded is recorded, not copied again.
game.files["SecondNature/legacy.a.txt"], game.files["SecondNature/legacy.b.txt"] = nil, nil
Legacy.reset()
check(Legacy.machine(), "the destination exists: recorded without copying")
check(Store.load("legacy")["file:autopilot.shelter"], "on record")

-- 5. A survivor's values and ledger, re-keyed from the former owner string ---------------------------------------------------
local FILED = { "Receipt", "Kitchen", "Leftovers", "SetAside", "Recovery", "Loops", "Mechanics", "Roam", "Traps", "Glass", "GlassRound" }
local function declare(State)
    for _, key in ipairs(FILED) do State.declare("autopilot", key) end
    for _, key in ipairs({ "Preferences", "PainCare", "ReadHistory", "LastCompleted" }) do State.declare("autopilot", key, { filed = false }) end
end
Legacy, Settings, Store, State, Owner = modules()
game.files["SecondNature/legacy.a.txt"], game.files["SecondNature/legacy.b.txt"] = nil, nil
declare(State)
local ann, bob = player("", "Ann", 0), player("", "Bob", 1)
F.writeSaved("AutoMindful/saved.txt", {
    [F.ownerOf(ann)] = { AutoMindfulReceipt = { v = 1, receipts = { fitness = { note = 'a "q"\n\\', hands = { primary = 7, secondary = false } } } },
        AutoMindfulKitchen = "plan:fitness|alternate", AutoMindfulLoops = { smithing = "no tongs" } },
    [F.ownerOf(bob)] = { AutoMindfulKitchen = "recovery" },
    ["sp:Other:Sandbox||Cat Doe|0"] = { AutoMindfulKitchen = "someone else" },
})
F.writeOpened("AutoMindful/opened.txt", F.ownerOf(ann), {
    doors = { { key = "10:10|11:10|0", ax = 10, ay = 10, bx = 11, by = 10, z = 0, hx = 10, hy = 10, hours = 5.5, tag = "t1" } },
    cars = { { script = "Base.Van", door = "DoorFrontLeft", x = 20, y = 30, z = 0, hours = 6, keyId = 99 } } }, 1700000000)
ann.data.AutoMindfulPreferences = { collectNearby = false, folded = { a = true } }
ann.data.AutoMindfulPainCare = { attempted = true }
ann.data.AutoMindfulReadHistory = { ["item:5"] = 3 }
ann.data.AutoMindfulLastCompleted = { id = "x" }
ann.data.AutoMindfulSetAside = { { id = 1 } }         -- an older version's mod data, no row in the file
ann.data.SecondNatureBags = { keep = true }
eq(Legacy.character(ann), true, "a survivor whose keys are settled")
local rows = Store.load("sp-Save-77/state")
local key = Owner.character(ann)
eq(rows[key].Receipt.v, 1, "the receipt is under the new owner key")
eq(rows[key].Receipt.receipts.fitness.hands.primary, 7, "whole")
eq(rows[key].Receipt.receipts.fitness.hands.secondary, false, "booleans stay booleans")
eq(rows[key].Receipt.receipts.fitness.note, 'a "q"\n\\', "text with quotes, line breaks and backslashes")
eq(rows[key].Kitchen, "plan:fitness|alternate", "a plain value")
eq(rows[key].Loops.smithing, "no tongs", "a table")
eq(rows[key].SetAside[1].id, 1, "a value an older version kept only in the mod data is adopted")
eq(ann.data.SecondNatureReceipt.v, 1, "and the mirror holds it under the new mod data name")
eq(ann.data.SecondNatureKitchen, "plan:fitness|alternate", "mod data key SecondNature<Name>")
eq(ann.data.SecondNaturePreferences.collectNearby, false, "mod data only keys move to the new names")
eq(ann.data.SecondNaturePainCare.attempted, true, "all four")
eq(ann.data.SecondNatureReadHistory["item:5"], 3, "all four")
eq(ann.data.SecondNatureLastCompleted.id, "x", "all four")
eq(ann.data.SecondNatureBags.keep, true, "a key that already had the new name is as it was")
eq(ann.data.AutoMindfulKitchen, nil, "(nothing of the former mod data was needed for the rows)")
eq(rows[Owner.character(bob)], nil, "another survivor's rows are not copied for this one")
local ledger = Store.load("autopilot/sp-Save-77/" .. key .. "/opened")
eq(ledger.doors[1].key, "10:10|11:10|0", "the door ledger of this survivor")
eq(ledger.doors[1].hours, 5.5, "its numbers")
eq(ledger.doors[1].tag, "t1", "its tag")
eq(ledger.cars[1].script, "Base.Van", "cars")
eq(ledger.cars[1].keyId, 99, "car key id")
check(game.files["AutoMindful/saved.txt"]:find("plan:fitness|alternate", 1, true), "the former file is left as it was")
-- Bob later.
eq(Legacy.character(bob), true, "the other survivor, when they play")
eq(Store.load("sp-Save-77/state")[Owner.character(bob)].Kitchen, "recovery", "gets their own")
eq(Store.load("autopilot/sp-Save-77/" .. Owner.character(bob) .. "/opened"), nil, "no ledger rows, no file")
-- Not twice: Ann's cleared receipt does not come back from the former file.
State.set(ann, "Receipt", nil, { now = true })
State.flush()
Legacy, Settings, Store, State, Owner = modules()
declare(State)
local ann2 = player("", "Ann", 0)
eq(Legacy.character(ann2), true, "a new session")
eq(State.get(ann2, "Receipt"), nil, "what the survivor cleared is not copied back")
-- Keys not settled: false.
world.client = true
eq(Legacy.character(player("", "Ann", 0)), false, "on a server the identity is not settled before the user name arrives")
world.client = false
-- An interrupted copy is retried: the state file cannot be written.
Legacy, Settings, Store, State, Owner = modules()
declare(State)
game.files["SecondNature/legacy.a.txt"], game.files["SecondNature/legacy.b.txt"] = nil, nil
game.files["SecondNature/sp-Save-77/state.a.txt"], game.files["SecondNature/sp-Save-77/state.b.txt"] = nil, nil
game.broken = "SecondNature/sp-Save-77/state"
eq(Legacy.character(player("", "Ann", 0)), false, "the survivor's file cannot be written")
game.broken = nil
eq(Store.load("legacy")["file:autopilot.saved@sp-Save-77/" .. key], nil, "so nothing is recorded")
Legacy, Settings, Store, State, Owner = modules()
declare(State)
eq(Legacy.character(player("", "Ann", 0)), true, "retried")
eq(Store.load("sp-Save-77/state")[key].Kitchen, "plan:fitness|alternate", "and copied")

-- 6. Review round: nothing is recorded before the destination is verified ------------------------------------------------------
-- (Owner keys here are worked from the spec: <world key> = sp-<save>-<id>, <character key> = <user>-<forename>-<surname>-<number>,
-- with no account name in single player: "sp-Save-77" and "-Ann-Doe-0".)
local function reset(files)
    Legacy, Settings, Store, State, Owner = modules()
    PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
    game.files["SecondNature/legacy.a.txt"], game.files["SecondNature/legacy.b.txt"] = nil, nil
    for _, id in ipairs({ "77", "78", "79" }) do
        for _, copy in ipairs({ "a", "b" }) do game.files["SecondNature/sp-Save-" .. id .. "/state." .. copy .. ".txt"] = nil end
    end
end
-- A save of Mod Options that keeps failing leaves the value in memory only: the second try must not record it either.
reset()
game.files["ModOptions.ini"] = original
game.files["SecondNature/legacy-options.txt"] = nil
Settings.register(decls)
PZAPI.ModOptions:load()
Legacy.snapshot()
game.broken = "ModOptions"
eq(Legacy.settings(), false, "the page cannot be saved")
eq(Settings.get("autopilot.searchRadius"), 17, "(the value is in memory)")
eq(Legacy.settings(), false, "still cannot, and the value being in memory does not make it carried")
eq(Store.load("legacy"), nil, "nothing is on record")
game.broken = nil
check(Legacy.settings(), "saved at last")
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
Settings.register(decls)
PZAPI.ModOptions:load()
eq(Settings.get("autopilot.searchRadius"), 17, "a fresh registry loaded from the disk has the value")
eq(Settings.get("autopilot.rejoinDelay"), "30 seconds", "and the combo")
check(Store.load("legacy")["option:AutoMindful:searchRadius"], "and only then is it on record")

-- A survivor's values: the state file refuses the write, a second try in the same session still has them only in memory.
reset()
declare(State)
game.files["AutoMindful/saved.txt"] = nil
local ann = player("", "Ann", 0)
F.writeSaved("AutoMindful/saved.txt", { [F.ownerOf(ann)] = { AutoMindfulKitchen = "plan:fitness|alternate" } })
game.files["AutoMindful/opened.txt"] = nil
game.broken = "SecondNature/sp-Save-77/state"
eq(Legacy.character(ann), false, "the survivor's file cannot be written")
eq(Legacy.character(ann), false, "a second try, with the value now in memory: still not written, so not done")
eq((Store.load("legacy") or {})["file:autopilot.saved@sp-Save-77/-Ann-Doe-0"], nil, "nothing is on record")
game.broken = nil
eq(Legacy.character(ann), true, "once the file takes it")
Legacy, Settings, Store, State, Owner = modules()
declare(State)
local reloaded = player("", "Ann", 0)
eq(State.restore(reloaded), true, "a fresh State reads the file")
eq(State.get(reloaded, "Kitchen"), "plan:fitness|alternate", "and has the value, under the literal owner key")
eq(Store.load("sp-Save-77/state")["-Ann-Doe-0"].Kitchen, "plan:fitness|alternate", "(sp-Save-77, -Ann-Doe-0)")

-- 7. A recreated save, or a new game, with the same names is not the survivor the former files knew ---------------------------
check(Store.load("legacy")["claim:sp:Save:Sandbox||Ann Doe|0"] == "sp-Save-77", "the first world to take the rows has claimed them")
world.data = { SecondNature = { world = "78" } }       -- the save was deleted and made again: another id, the same name
Legacy, Settings, Store, State, Owner = modules()
declare(State)
local twin = player("", "Ann", 0)
eq(Legacy.character(twin), true, "the new world's survivor is settled")
eq(State.get(twin, "Kitchen"), nil, "and has not inherited the old survivor's values")
eq(Store.load("sp-Save-78/state"), nil, "nothing was filed under the new world")
-- A game that is new: nobody has claimed Bob's rows, but the world was just made.
world.data = { SecondNature = { world = "79" } }
Legacy, Settings, Store, State, Owner = modules()
declare(State)
Owner.begin(true)
Legacy.newGame()
eq(Store.load("legacy")["world:sp-Save-79"], "new", "a new game is marked")
local bob79 = player("", "Bob", 1)
eq(Legacy.character(bob79), true, "its survivor is settled")
eq(State.get(bob79, "Kitchen"), nil, "and a Bob of the same name has none of the former Bob's values")
world.data = { SecondNature = { world = "77" } }

-- 8. The job a survivor left waits for their former values; the mod data keys are copied without any key -------------------------
reset()
declare(State)
local named = player("", "Ann", 0)
F.writeSaved("AutoMindful/saved.txt", { [F.ownerOf(named)] = { AutoMindfulRecovery = true } })
-- Their name has not arrived yet (on a server the descriptor and account can come after the player).
local late = player("", "Ann", 0)
local lateDescriptor = late.getDescriptor
late.getDescriptor = function() if late.ready then return lateDescriptor() end end
check(Legacy.waiting(late), "former values may be waiting for a survivor whose identity is not settled")
check(not (function() local none = ""; game.files["AutoMindful/saved.txt"] = none; Legacy.reset(); return Legacy.waiting(late) end)(),
    "nothing waits when the former file holds nothing")
F.writeSaved("AutoMindful/saved.txt", { [F.ownerOf(named)] = { AutoMindfulRecovery = true } })
Legacy, Settings, Store, State, Owner = modules()
declare(State)
late.data.AutoMindfulPreferences = { collectNearby = false }
late.data.AutoMindfulReadHistory = { ["item:1"] = 2 }
Legacy.mirror(late)
eq(late.data.SecondNaturePreferences.collectNearby, false, "the mod data keys come over before any key is known")
eq(late.data.SecondNatureReadHistory["item:1"], 2, "all of them")
late.data.SecondNaturePreferences = nil
Legacy.mirror(late)
eq(late.data.SecondNaturePreferences, nil, "once (a cleared one is not copied again)")
eq(Legacy.character(late), false, "not settled")
check(Legacy.waiting(late), "still waiting")
late.ready = true
check(Legacy.waiting(late), "until the migration is done")
eq(Legacy.character(late), true, "migrated when the keys are there")
eq(State.get(late, "Recovery"), true, "the former Autopilot-on key arrived")
eq(Legacy.waiting(late), false, "and nothing waits any more")
check(Store.load("legacy")["file:autopilot.mirror@sp-Save-77/-Ann-Doe-0"], "the mod data copy is on record")
check(not Legacy.waiting(player("", "Zed", 3)), "a survivor that has nothing of the former files has nothing to wait for")

-- 9. A former mod that is still enabled does not freeze what is carried ------------------------------------------------------
reset()
local function lootboxPage(value)
    PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
    local box = PZAPI.ModOptions:create("LootBox", "LootBox")
    box:addTickBox("activateClickedContainer", "n", true, "").value = value
    PZAPI.ModOptions:save()
    local text = game.files["ModOptions.ini"]
    PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
    return text
end
game.files["keysB42.ini"] = nil
game.files["ModOptions.ini"] = lootboxPage(false)
game.files["SecondNature/legacy-options.txt"] = nil
world.mods = { LootBox = true }
Legacy.snapshot()
check(table.concat(game.lines("SecondNature/legacy-options.txt"), "\n"):find("activateClickedContainer|false", 1, true), "the first snapshot")
game.files["ModOptions.ini"] = lootboxPage(true)     -- the player changes it while LootBox is still enabled
Legacy.reset()
Legacy.snapshot()
check(table.concat(game.lines("SecondNature/legacy-options.txt"), "\n"):find("activateClickedContainer|true", 1, true), "the next load renews it")
world.mods = {}
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict = {}, {}
Settings.register(decls)
PZAPI.ModOptions:load()
check(Legacy.settings(), "LootBox is gone")
eq(Settings.get("logistics.activateClickedContainer"), true, "the last value the player chose is the one carried")
game.files["ModOptions.ini"] = lootboxPage(false)    -- (a page left in the file, changed again after it was carried)
Legacy.reset()
Legacy.snapshot()
check(table.concat(game.lines("SecondNature/legacy-options.txt"), "\n"):find("activateClickedContainer|true", 1, true), "what is carried is not renewed")

-- 10. LootBox key bindings keep an explicit unbinding, the alternate key and the modifiers ------------------------------------
reset()
game.files["ModOptions.ini"] = ""
game.files["SecondNature/legacy-options.txt"] = nil
game.files["keysB42.ini"] = "VERSION=2\nLootBoxCurrentJob=key:0\nLootBoxScrollBottom=key:33;altCode:34;ctrl:true\nLootBoxScrollTop=key:36;shift:true;alt:true\n"
nativeKeys.LootBoxScrollBottom = nil
local keyPage = {
    { id = "logistics", title = "Logistics", settings = {
        { id = "currentJob", kind = "key", default = 65, label = "a" },
        { id = "scrollTop", kind = "key", default = 0, label = "b" },
        { id = "scrollBottom", kind = "key", default = 0, label = "c" } } } }
Settings.register(keyPage)
PZAPI.ModOptions:load()
Legacy.snapshot()
check(Legacy.settings(), "key bindings carried")
eq(Settings.key("logistics.currentJob"), 0, "a binding the player unbound stays unbound (the default does not come back)")
eq(Settings.key("logistics.scrollBottom"), 33, "the key")
eq(Settings.extra("logistics.scrollBottom").alt, 34, "the alternate key")
eq(Settings.extra("logistics.scrollBottom").ctrl, true, "and the modifier")
eq(Settings.extra("logistics.scrollTop").shift, true, "shift")
eq(Settings.extra("logistics.scrollTop").altKey, true, "and alt")
local events = S.events({ "OnKeyPressed" })
local Hooks = require "SecondNature/Core/Runtime/Hooks"
Hooks.enable("logistics")
local presses, ctrl = {}, false
function isCtrlKeyDown() return ctrl end
Settings.onKey("logistics.scrollBottom", function(_, k) presses[#presses + 1] = k end)
getNumActivePlayers = function() return 1 end
getSpecificPlayer = function() return player("", "Ann", 0) end
events.fire("OnKeyPressed", 33)
eq(#presses, 0, "Ctrl is asked for, as the game's own binding did")
ctrl = true
events.fire("OnKeyPressed", 33)
events.fire("OnKeyPressed", 34)
eq(table.concat(presses, ","), "33,34", "the key and its alternate")
isCtrlKeyDown, getNumActivePlayers, getSpecificPlayer = nil, nil, nil
Legacy.reset()
check(Legacy.settings() ~= nil, "(again)")
eq(Settings.key("logistics.currentJob"), 0, "and the unbinding stays")

S.pass("core/data/legacy" .. (stock and " (the game's own Mod Options code)" or ""))
