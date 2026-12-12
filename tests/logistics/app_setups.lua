-- The session's saved presets over the real core: Owner keys, Schema over Store on the game's file API as a double,
-- Options. The world and action boundaries are doubles; the category graph, the catalogue, Setups and the saved data run
-- for real. Expected values are the former suite's, with its data location now logistics/<world key>/<player key>/setups.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
S.events({ "OnTick", "OnPlayerUpdate", "OnKeyStartPressed", "OnSave", "OnDisconnect", "OnMainMenuEnter" })
package.loaded["TimedActions/ISTimedActionQueue"] = true

local worldName, username, player
function getSpecificPlayer() return player end
function getNumActivePlayers() return 1 end
function getWorld() return { getWorld = function() return worldName end } end
function isClient() return false end
ModData = { getOrCreate = function(name) game.modData = game.modData or {}; game.modData[name] = game.modData[name] or {}; return game.modData[name] end }
function ZombRand() return 1234 end
function getText(key) return key end
function getAllItems()
    return { size = function() return 2 end, get = function(_, index)
        return { getObsolete = function() return false end, isHidden = function() return false end,
            getFullName = function() return index == 0 and "Example.Widget" or "Base.Apple" end,
            getDisplayName = function() return index == 0 and "Widget" or "Apple" end,
            getDisplayCategory = function() return index == 0 and "Tool" or "Food" end }
    end }
end
package.loaded["SecondNature/Logistics/World"] = { new = function(_, state)
    return { key = function(_, container) return container.id end, itemId = function(_, item) return item.id end,
        discover = function() end, forgetGlance = function() end, observeNearby = function() return false end,
        protected = function(_, item) return state.keep[item.id] == true end }
end }
package.loaded["SecondNature/Logistics/Jobs"] = { new = function()
    return { status = function() return { state = "idle" } end, cancel = function() return true end,
        tick = function() end, start = function() return true end }
end }
package.loaded["SecondNature/Logistics/TillFull"] = { new = function() error("Unexpected consumption boundary") end }
package.loaded["SecondNature/Logistics/AutoPutAway"] = { yield = function() end, forget = function() end, onPlayerUpdate = function() end }
package.loaded["SecondNature/Logistics/AutoNeeds"] = { onPlayerUpdate = function() end, forget = function() end }
package.loaded["SecondNature/Logistics/GameWindows"] = { escapeCloses = function() return false end, keyDown = function() return false end }
package.loaded["SecondNature/Logistics/Spotted"] = { standIn = function() return false end }
local App = require "SecondNature/Logistics/App"
local Schema = require "SecondNature/Core/Data/Schema"
local Options = require "SecondNature/Logistics/Options"
local Log = require "SecondNature/Core/Runtime/Log"
Log.module("logistics"):setLevel("detailed")
local STATE = { version = 1, steps = {} }
local SETUPS = { version = 1, steps = {} }
local function fixture()
    App.reset()
    game.files, game.modData, game.refuse = {}, nil, nil
    worldName, username = "server:one", "Alice"
    player = { getUsername = function() return username end, getPlayerNum = function() return 0 end,
        getCurrentSquare = function() return nil end, getSquare = function(self) return self.square end,
        square = { name = "current floor" } }
    return assert(App.get(0))
end

local function request(scope, destination)
    return { scope = scope or "inventory", includeInventory = true, includeBags = false,
        filter = { ids = { "native:Tool" }, types = { "Base.Bandage" }, all = false },
        destination = { kind = destination or "labels", labels = { "native:Tool" } },
        sourceLabels = { "native:Food" } }
end

local passed = 0
local function test(name, run)
    local app = fixture()
    run(app)
    passed = passed + 1
    S.pass(name)
end

test("a saved setup keeps only its scope, never native references, and Smart Take rebinds the visible containers", function(app)
    local Setups = require "SecondNature/Logistics/Setups"
    local saved = assert(Setups.request({scope = "lootPane", includeBags = true, includeInventory = true,
        sourceContainers = {{native = true}}, filter = {all = true}, destination = {kind = "inventory"}}))
    assert(saved.scope == "lootPane" and saved.sourceContainers == nil and not saved.includeBags and not saved.includeInventory)
    local visible = {{id = "a"}, {id = "b"}}
    app.world.smartLootSources = function(_, container, all) assert(container == nil and all); return visible end
    assert(app:resolveSetup(saved).sourceContainers == visible)
end)

test("remembering the last workflow follows the option, and a failed Options write changes nothing", function(app)
    assert(Options.get("rememberLastSetup") == true)
    assert(not Options.set("rememberLastSetup", "off") and Options.get("rememberLastSetup") == true)
end)

test("saved workflows survive restart without retaining runtime references", function(app)
    local setup = request("container", "container")
    local nativeRef = {}; nativeRef.self = nativeRef
    setup.sourceContainer, setup.destination.ref = nativeRef, nativeRef
    setup.callback = function() error("Must not be serialized") end
    local id = assert(app:saveSetup("  Store tools  ", setup))
    App.reset()
    app = assert(App.get(0))
    local presets = app:getSetups().presets
    assert(#presets == 1 and presets[1].id == id and presets[1].name == "Store tools")
    local saved = presets[1].setup
    assert(saved.sourceContainer == nil and saved.destination.ref == nil and saved.callback == nil)
    assert(saved.scope == "container" and saved.destination.kind == "container")
    assert(saved.includeInventory == true and saved.includeBags == false)
    assert(saved.filter.ids[1] == "native:Tool" and saved.filter.types[1] == "Base.Bandage")
    assert(saved.sourceLabels[1] == "native:Food")
    assert(saved.destination.labels[1] == "native:Tool")
    presets[1].setup.filter.types[1] = "Do.Not.Mutate"
    assert(app:getSetups().presets[1].setup.filter.types[1] == "Base.Bandage")
end)

test("a reused setup binds source and destination to the freshly clicked containers", function(app)
    local id = assert(app:saveSetup("Move between selected containers", request("container", "container")))
    local first, second, third = { id = "first" }, { id = "second" }, { id = "third" }
    local resolved = assert(app:loadSetup(id, { sourceContainer = first, targetContainer = second }))
    assert(resolved.sourceContainer == first and resolved.destination.ref == second)
    resolved = assert(app:loadSetup(id, { container = third }))
    assert(resolved.sourceContainer == third and resolved.destination.ref == third)
    assert(not app:loadSetup(id, {}))
end)

test("vehicle presets use remembered routing and floor presets use the current target", function(app)
    local setup = request("inventory", "vehicle")
    setup.destination.ref = {oldVehicle = true}
    assert(not app:saveSetup("Unidentifiable car", setup), "never redirect a specific choice to the remembered car")
    setup.destination.ref = nil
    local car = assert(app:saveSetup("Haul to my car", setup))
    local resolved = assert(app:loadSetup(car, { vehicle = { otherVehicle = true } }))
    assert(resolved.destination.kind == "vehicle" and resolved.destination.ref == nil)
    local vehicle = {getKeyId = function() return 103 end, getScriptName = function() return "Base.Van" end}
    setup.destination.ref = vehicle
    local selected = assert(app:saveSetup("Use this van", setup))
    local Vehicles = require "SecondNature/Core/World/Vehicles"
    local find = Vehicles.find
    Vehicles.find = function(keyId, model)
        assert(keyId == 103 and model == "Base.Van")
        return vehicle
    end
    assert(assert(app:loadSetup(selected, {})).destination.ref == vehicle)
    Vehicles.find = function() return nil, "unloaded" end
    assert(not app:loadSetup(selected, {}))
    Vehicles.find = find
    local floor = assert(app:saveSetup("Drop here", request("inventory", "floor")))
    local clicked = { name = "clicked floor" }
    assert(app:loadSetup(floor, { square = clicked }).destination.ref == clicked)
    assert(app:loadSetup(floor, {}).destination.ref == player.square)
    local moved = { name = "new player square" }; player.square = moved
    assert(app:loadSetup(floor, {}).destination.ref == moved)
end)

test("an area workflow can request a fresh picker or reuse finite integer corners", function(app)
    local id = assert(app:saveSetup("Choose area", request("area", "inventory")))
    assert(app:loadSetup(id, {}).area == nil)
    local setup = request("area", "inventory")
    setup.area = { x1 = -2, y1 = 1, x2 = 4, y2 = 5, z = -1 }
    assert(app:saveSetup("Known area", setup, id))
    local area = assert(app:loadSetup(id, {})).area
    assert(area.x1 == -2 and area.y1 == 1 and area.x2 == 4 and area.y2 == 5 and area.z == -1)
end)

test("presets remain independent between worlds and player accounts", function(app)
    local id = assert(app:saveSetup("Alice tools", request()))
    assert(app.path:find("logistics/", 1, true), "kept under the module's own folder")
    worldName = "server:two"
    assert(#App.get(0):getSetups().presets == 0)
    worldName, username = "server:one", "Bob"
    assert(#App.get(0):getSetups().presets == 0)
    username = "Alice"
    local restored = App.get(0):getSetups().presets
    assert(#restored == 1 and restored[1].id == id and restored[1].name == "Alice tools")
end)

test("updating a preset retains its ID and deleting it never aliases a later setup", function(app)
    local first = assert(app:saveSetup("First", request()))
    assert(app:saveSetup("Renamed", request("room", "inventory"), first) == first)
    assert(#app:getSetups().presets == 1 and app:getSetups().presets[1].name == "Renamed")
    assert(app:deleteSetup(first))
    App.reset(); app = assert(App.get(0))
    local second = assert(app:saveSetup("Second", request()))
    assert(second ~= first and not app:loadSetup(first, {}))
    assert(not app:saveSetup("Missing", request(), first))
end)

test("last workflow survives reopening and its preference can suspend remembering", function(app)
    assert(app:rememberSetup(request("building", "vehicle")))
    App.reset(); app = assert(App.get(0))
    assert(app:lastSetup({}).scope == "building")
    assert(Options.set("rememberLastSetup", false))
    assert(app:rememberSetup(request("room", "inventory")))
    assert(app:lastSetup({}) == nil)
    assert(app:getSetups().lastSetup.scope == "building")
    assert(Options.set("rememberLastSetup", true))
    assert(app:lastSetup({}).scope == "building")
end)

test("failed setup writes preserve the last workflow preset list and next identity", function(app)
    local first = assert(app:saveSetup("First", request()))
    assert(app:rememberSetup(request("room", "inventory")))
    game.refuse = true
    assert(not app:saveSetup("Unwritten", request()))
    assert(not app:deleteSetup(first))
    assert(not app:rememberSetup(request("building", "vehicle")))
    assert(#app:getSetups().presets == 1 and app:lastSetup({}).scope == "room")
    game.refuse = nil
    local second = assert(app:saveSetup("Second", request()))
    assert(first == "setup:1" and second == "setup:2")
    App.reset(); app = assert(App.get(0))
    assert(#app:getSetups().presets == 2 and app:lastSetup({}).scope == "room")
end)

test("invalid request shapes are rejected without losing an existing setup", function(app)
    assert(app:saveSetup("Valid", request()))
    local invalid = {
        { scope = "unknown" }, { scope = false }, { destination = false }, { filter = false },
        { destination = { kind = "unknown" } }, { includeBags = "yes" },
        { filter = { ids = { [1] = "native:Tool", [3] = "native:Food" } } },
        { filter = { types = false } }, { sourceLabels = { "not-a-category" } },
        { area = { x1 = 0, y1 = 0, x2 = 1, y2 = 1, z = 0 / 0 } },
        { area = { x1 = 2, y1 = 0, x2 = 1, y2 = 1, z = 0 } },
    }
    local cycle = {}; cycle[1] = cycle
    invalid[#invalid + 1] = { filter = { ids = cycle } }
    for _, setup in ipairs(invalid) do assert(not app:saveSetup("Invalid", setup)) end
    assert(not app:saveSetup("   ", request()))
    assert(not app:saveSetup(string.rep("x", 81), request()))
    assert(not app:saveSetup("Bad\nName", request()))
    assert(#app:getSetups().presets == 1 and app:getSetups().presets[1].name == "Valid")
end)

test("matching setups normalize all carried sources and retain only portable destination mode", function(app)
    local setup = request("room", "matching")
    setup.destination.mode = "displayed"
    local native = {}; native.self = native
    setup.sourceContainer, setup.destination.targets = native, {{container = native, types = {['Base.Apple'] = true}}}
    local id = assert(app:saveSetup("All carried matches", setup))
    assert(setup.scope == "room" and setup.includeBags == false and setup.includeInventory == true)
    App.reset(); app = assert(App.get(0))
    local resolved = assert(app:loadSetup(id, {}))
    assert(resolved.scope == "inventory" and resolved.includeBags == true and resolved.includeInventory == false)
    assert(resolved.destination.kind == "matching" and resolved.destination.mode == "displayed")
    assert(resolved.sourceContainer == nil and resolved.destination.targets == nil and resolved.destination.ref == nil)
end)

test("matching modes are bounded and invalid updates preserve an existing setup", function(app)
    local setup = request("inventory", "matching")
    local id = assert(app:saveSetup("Nearby matches", setup))
    assert(app:loadSetup(id, {}).destination.mode == "nearby")
    for _, mode in ipairs({"everywhere", false, 3}) do
        setup.destination.mode = mode
        assert(not app:saveSetup("Invalid matching mode", setup, id))
        local existing = app:getSetups().presets[1]
        assert(existing.name == "Nearby matches" and existing.setup.destination.mode == "nearby")
    end
end)

test("Smart Take unwanted exclusion survives named and remembered setup roundtrips", function(app)
    local setup = request("container", "inventory")
    setup.excludeUnwanted, setup.sourceLabels = true, {}
    local id = assert(app:saveSetup("Smart Take All", setup))
    assert(app:rememberSetup(setup))
    App.reset(); app = assert(App.get(0))
    local source = {id = "selected-container"}
    local named = assert(app:loadSetup(id, {container = source}))
    local remembered = assert(app:lastSetup({container = source}))
    assert(named.excludeUnwanted == true and remembered.excludeUnwanted == true)
    assert(named.sourceContainer == source and remembered.sourceContainer == source)
    assert(named.destination.kind == "inventory" and remembered.destination.kind == "inventory")
end)

test("unwanted exclusion accepts booleans and rejects invalid setup updates", function(app)
    local setup = request()
    local id = assert(app:saveSetup("Existing workflow", setup))
    assert(app:loadSetup(id, {}).excludeUnwanted == false)
    for _, value in ipairs({"yes", 1, {}}) do
        setup.excludeUnwanted = value
        assert(not app:saveSetup("Invalid unwanted policy", setup, id))
        assert(app:getSetups().presets[1].name == "Existing workflow")
        assert(app:loadSetup(id, {}).excludeUnwanted == false)
    end
    setup.excludeUnwanted = false
    assert(app:saveSetup("Existing workflow", setup, id))
end)

test("damaged presets are dropped one by one and the rest stay usable", function(app)
    assert(Schema.save(app.path .. "/setups", {nextId = 2, presets = {
        {id = "setup:1", name = "One", setup = request()}, {id = "setup:1", name = "Duplicate", setup = request()},
        {id = "setup:7", name = "Seven", setup = {scope = "nowhere"}}, "junk"}, lastSetup = {scope = "nowhere"}}, SETUPS))
    App.reset(); app = assert(App.get(0))
    local saved = app:getSetups()
    assert(#saved.presets == 1 and saved.presets[1].name == "One" and saved.lastSetup == nil)
    local id = assert(app:saveSetup("Two", request()))
    assert(id ~= "setup:1")
end)

test("deleting a category removes it from presets and keeps the preset", function(app)
    local category = assert(App.saveCategory({name = "Temporary", types = {"Example.Widget"}, includes = {}}))
    local setup = request(); setup.filter.ids = {category, "native:Tool"}
    local id = assert(app:saveSetup("Temporary category workflow", setup))
    assert(App.deleteCategory(category))
    local resolved = assert(app:loadSetup(id, {}))
    assert(#resolved.filter.ids == 1 and resolved.filter.ids[1] == "native:Tool")
end)

test("at most 32 presets are kept", function(app)
    for index = 1, 32 do assert(app:saveSetup("Preset " .. index, request())) end
    assert(not app:saveSetup("Thirty-third", request()) and #app:getSetups().presets == 32)
end)

S.pass(passed .. " setup integration cases (explicit world/action and file doubles)")
