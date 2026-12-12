-- Setups: validation of job requests and saved presets (what a preset may hold, never native references), plus the
-- settings the module declares (Options): the defaults the former preferences page had. Expected values are the
-- former suite's, which came from the game's own flows.
if package and package.path and package.path ~= "" then
    package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
end

local Setups = require "SecondNature/Logistics/Setups"
local Options = require "SecondNature/Logistics/Options"

local passed = 0
local function test(name, run)
    run()
    passed = passed + 1
    print("PASS " .. name)
end

local function request(scope, destination)
    return { scope = scope or "inventory", includeInventory = true, includeBags = false,
        filter = { ids = { "native:Tool" }, types = { "Base.Bandage" }, all = false },
        destination = { kind = destination or "labels", labels = { "native:Tool" } },
        sourceLabels = { "native:Food" } }
end

test("a request keeps only its scope, never native references or callbacks", function()
    local setup = request("container", "container")
    local nativeRef = {}; nativeRef.self = nativeRef
    setup.sourceContainer, setup.destination.ref = nativeRef, nativeRef
    setup.callback = function() error("Must not be serialized") end
    local saved = assert(Setups.request(setup))
    assert(saved.sourceContainer == nil and saved.destination.ref == nil and saved.callback == nil)
    assert(saved.scope == "container" and saved.destination.kind == "container")
    assert(saved.includeInventory == true and saved.includeBags == false)
    assert(saved.filter.ids[1] == "native:Tool" and saved.filter.types[1] == "Base.Bandage")
    assert(saved.sourceLabels[1] == "native:Food")
end)

test("the loot pane scope drops carried sources", function()
    local saved = assert(Setups.request({scope = "lootPane", includeBags = true, includeInventory = true,
        sourceContainers = {{native = true}}, filter = {all = true}, destination = {kind = "inventory"}}))
    assert(saved.scope == "lootPane" and saved.sourceContainers == nil and not saved.includeBags and not saved.includeInventory)
end)

test("invalid request shapes are rejected", function()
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
    for _, setup in ipairs(invalid) do assert(not Setups.request(setup)) end
end)

test("preset names are trimmed and bounded", function()
    assert(Setups.name("  Store tools  ") == "Store tools")
    assert(not Setups.name("   ") and not Setups.name(string.rep("x", 81)) and not Setups.name("Bad\nName"))
    assert(not Setups.name(false))
end)

test("matching setups normalize all carried sources and keep only the portable mode", function()
    local setup = request("room", "matching")
    setup.destination.mode = "displayed"
    local native = {}; native.self = native
    setup.sourceContainer, setup.destination.targets = native, {{container = native, types = {['Base.Apple'] = true}}}
    local saved = assert(Setups.request(setup))
    assert(saved.scope == "inventory" and saved.includeBags == true and saved.includeInventory == false)
    assert(saved.destination.kind == "matching" and saved.destination.mode == "displayed")
    assert(saved.sourceContainer == nil and saved.destination.targets == nil and saved.destination.ref == nil)
    setup.destination.mode = nil
    assert(assert(Setups.request(setup)).destination.mode == "nearby")
    for _, mode in ipairs({"everywhere", false, 3}) do
        setup.destination.mode = mode
        assert(not Setups.request(setup))
    end
end)

test("unwanted exclusion accepts booleans only", function()
    local setup = request()
    assert(assert(Setups.request(setup)).excludeUnwanted == false)
    setup.excludeUnwanted = true
    assert(assert(Setups.request(setup)).excludeUnwanted == true)
    for _, value in ipairs({"yes", 1, {}}) do
        setup.excludeUnwanted = value
        assert(not Setups.request(setup))
    end
end)

test("presets are added, updated by id and bounded at 32", function()
    local document = { nextId = 1, presets = {} }
    local id = assert(Setups.add(document, "One", request()))
    assert(id == "setup:1" and document.nextId == 2 and document.presets[1].name == "One")
    assert(Setups.add(document, "Renamed", request("room"), id) == id and #document.presets == 1)
    assert(document.presets[1].name == "Renamed" and document.presets[1].setup.scope == "room")
    assert(not Setups.add(document, "Missing", request(), "setup:9"))
    assert(not Setups.add(document, "Bad", { scope = "nowhere" }) and #document.presets == 1)
    for index = 2, 32 do assert(Setups.add(document, "Preset " .. index, request())) end
    assert(not Setups.add(document, "Thirty-third", request()) and #document.presets == 32)
end)

test("damaged presets are dropped one by one and the rest stay usable", function()
    local document, dropped = Setups.document({ nextId = 2, presets = {
        {id = "setup:1", name = "One", setup = request()}, {id = "setup:1", name = "Duplicate", setup = request()},
        {id = "setup:7", name = "Seven", setup = {scope = "nowhere"}}, "junk"}, lastSetup = {scope = "nowhere"} })
    assert(#document.presets == 1 and document.presets[1].name == "One" and document.lastSetup == nil)
    assert(#dropped == 4, #dropped)
    local id = assert(Setups.add(document, "Two", request()))
    assert(id == "setup:2", id)
    local empty, why = Setups.document("junk")
    assert(#empty.presets == 0 and empty.nextId == 1 and #why == 1)
end)

test("the module's switches have the former defaults", function()
    for _, name in ipairs({ "tillFullEnabled", "contextMenus", "inventoryShortcuts", "worldShortcuts", "vehicleShortcuts",
        "categoryShortcuts", "savedShortcuts", "matchingTransferButtons", "rememberLastSetup", "jobBar", "detailedLog",
        "smartTakeAllContainers", "condenseButton", "activateClickedContainer" }) do
        assert(Options.defaults[name] == true, name)
    end
    for _, name in ipairs({ "tillFullBothNeeds", "confirmQuickMoves", "confirmQuickCleanup", "confirmBinReviews",
        "condenseRebalance", "condenseUseUnequipped", "condenseNested" }) do
        assert(Options.defaults[name] == false, name)
    end
    local count = 0
    for _ in pairs(Options.defaults) do count = count + 1 end
    assert(count == 38, "37 switches and the clicked-container switch, got " .. count)
end)

test("a saved search preserves both matching and reach, invalid searches never widen to all", function()
    local value = request("radius", "vehicle")
    value.radius, value.filter = 12, {query = "/^base[.]soap$/"}
    local saved = assert(Setups.request(Setups.copy(value)))
    assert(saved.radius == 12 and saved.filter.query == value.filter.query and saved.destination.kind == "vehicle")
    value.destination.ref = {getKeyId = function() return 27 end, getScriptName = function() return "Base.Van" end}
    local selected = assert(Setups.request(value))
    local again = assert(Setups.request(selected))
    assert(not again.destination.ref and again.destination.keyId == 27 and again.destination.model == "Base.Van")
    value.destination.ref = {}
    assert(not Setups.request(value), "an unidentifiable vehicle cannot be saved as My vehicle")
    value.destination.ref = nil
    for _, bad in ipairs({"", "  ", "apple,,pear", "/[x/", "/unfinished", "//"}) do
        value.filter.query = bad
        assert(not Setups.request(value), bad)
    end
    value.filter = {query = "apple", all = true}
    assert(not Setups.request(value))
    value.filter = {query = "apple"}
    for _, bad in ipairs({0, 1.5, 31}) do value.radius = bad; assert(not Setups.request(value)) end
end)

print(passed .. " setup validation cases passed")
