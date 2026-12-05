-- DEP-02 (PRD section 21): Map declares no dependency on another mod and runs with nothing but the core under it. Expected
-- values come from the requirement as written, not from the code: Loot Tracker and the navigation and map feature mods must
-- be absent on client and server and the module must still execute, so no file of the mod's may name a mod to require, and
-- what the module loads is the core and its own files (other modules are never needed).
--   lua5.1 tests/map/package_independent.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq = T.test, T.eq

-- mod.info is lines of key=value; the game reads a dependency from require=<mod id> (and several from a comma list).
local function slurp(path)
    local f = assert(io.open(path, "rb"), path)
    local text = f:read("*a")
    f:close()
    return text
end
local function modInfo(path)
    local out = {}
    for line in slurp(path):gmatch("[^\r\n]+") do
        local key, value = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if key then out[key] = value end
    end
    return out
end

test("mod.info names no mod to require", function()
    if not T.isPlain then T.skip("plain Lua only") end
    for _, path in ipairs({ "mods/SecondNature/mod.info", "mods/SecondNature/common/mod.info", "mods/SecondNature/42/mod.info" }) do
        local info = modInfo(path)
        eq(info.id, "SecondNature", path .. " id")
        eq(info.require, nil, path .. " require")
        eq(info.pack, nil, path .. " pack")
        eq(info.tiledef, nil, path .. " tiledef")
    end
end)

test("the Workshop description does not present another mod as bundled or required", function()
    if not T.isPlain then T.skip("plain Lua only") end
    local text = slurp("workshop/workshop.txt")
    eq(text:find("[Rr]equires", 1, false), nil, "workshop.txt says the mod requires something")
    eq(text:find("Loot Tracker", 1, true), nil, "workshop.txt names Loot Tracker")
end)

test("the module's wiring loads the core and Map files only", function()
    -- Every require made while the module's entry files and the game adapter load is noted; it must name the core, Map, or one
    -- of the game's own libraries (ISUI, the vanilla Lua folders), never another module of Second Nature or another mod.
    local seen = {}
    local real = require
    function require(name)
        seen[#seen + 1] = name
        return real(name)
    end
    T.S.load("core/ui/doubles.lua")
    for _, name in ipairs({ "Feature", "Install", "Game", "Options" }) do
        package.loaded["SecondNature/Map/" .. name] = nil
        real("SecondNature/Map/" .. name)
    end
    require = real
    assert(#seen > 10, "the wiring requires its parts")
    for _, name in ipairs(seen) do
        local mine = name:match("^SecondNature/(%a+)/")
        local ok = (mine == nil and name:match("^ISUI/") ~= nil) or mine == "Core" or mine == "Map"
        assert(ok, "the module requires " .. name)
    end
end)

T.finish()
