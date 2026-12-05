-- DEP-02 (PRD section 21): the package declares no dependency on another mod and ships nothing that runs on a server.
-- Expected values come from the requirement as written, not from the code: Loot Tracker and the navigation and map
-- feature mods must be absent on client and server and the package must still execute, so mod.info may not name any
-- mod to require, and the mod ships Lua for the client only (its description says "Client only").
--   lua5.1 tests/run.lua [path to the game's media folder] package_independent
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local MOD = "Contents/mods/KnoxAtlas/"

local function slurp(path)
    local f = assert(io.open(path, "rb"), path)
    local text = f:read("*a")
    f:close()
    return text
end

-- mod.info is lines of key=value; the game reads a dependency from require=<mod id> (and several from a comma list).
local function modInfo(path)
    local out = {}
    for line in slurp(path):gmatch("[^\r\n]+") do
        local key, value = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if key then out[key] = value end
    end
    return out
end

test("mod.info names no mod to require", function()
    local info = modInfo(MOD .. "42/mod.info")
    eq(info.id, "KnoxAtlas", "id")
    eq(info.require, nil, "require")
    eq(info.pack, nil, "pack")
    eq(info.tiledef, nil, "tiledef")
end)

test("the Workshop description does not present another mod as bundled or required", function()
    local text = slurp("workshop.txt")
    eq(text:find("[Rr]equires", 1, false), nil, "workshop.txt says the mod requires something")
    eq(text:find("Loot Tracker", 1, true), nil, "workshop.txt names Loot Tracker")
end)

test("the mod ships Lua for the client only", function()
    local list = io.popen("find " .. MOD .. " -path '*/media/lua/*' -name '*.lua' | sort")
    local clientOnly, other = 0, {}
    for path in list:lines() do
        if path:find("/media/lua/client/", 1, true) then clientOnly = clientOnly + 1 else other[#other + 1] = path end
    end
    list:close()
    eq(table.concat(other, ","), "", "Lua outside media/lua/client")
    if clientOnly < 1 then error("no client Lua found") end
end)

T.finish()
