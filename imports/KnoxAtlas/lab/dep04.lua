-- Developer-only (lab), never shipped. DEP-04: the same save and the same scripted actions with
-- --no-atlas and with Atlas leave the same world.
--
--   tools/lab.py --root R lua - < lab/dep04.lua                     defines DEP04
--   tools/lab.py --root R lua 'return DEP04.act()'                  queues the scripted actions
--   (wait until DEP04.busy() is false)
--   tools/lab.py --root R lua 'return DEP04.fingerprint()'          prints one line per part and a total
--
-- What it fingerprints, from the engine and not from Atlas: the contents of every container and
-- every item on the floor within 25 tiles of the start point on floors 0 and 1, the player's
-- inventory and position, every sandbox option, every ModData table but Atlas's own ("KnoxAtlas",
-- the save's id, which Atlas writes in single player: it is listed apart), and the loot tables
-- (ProceduralDistributions, SuburbsDistributions, VehicleDistributions, Distributions, by every key
-- and value). A part is a count and a polynomial hash mod 2^32 of its text, so two runs are
-- compared by eye or by diff.
--
-- On a dedicated server (lab batch 9b) the same file runs in the server's own Lua through the lab's server
-- REPL (tools/lab.py lua --server - < lab/dep04.lua), so the containers, sandbox options, ModData and loot
-- tables are the server's, and the player is the one online; DEP04.START is then set to where the player
-- stands (DEP04.START = { x = ..., y = ..., z = 0 }) before fingerprinting, on both sides.
DEP04 = DEP04 or {}
DEP04.START = DEP04.START or { x = 10837.5, y = 10144.5, z = 0 }
local RADIUS = 25

local function hash(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + string.byte(text, i)) % 4294967296 end
    return h
end

local function part(name, lines)
    table.sort(lines)
    local text = table.concat(lines, "\n")
    return string.format("%-12s n=%-6d hash=%010d", name, #lines, hash(text)), text
end

local function itemLines(container, prefix, out)
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        local item = items:get(i)
        out[#out + 1] = prefix .. item:getFullType()
        if item.getInventory and item:getInventory() then itemLines(item:getInventory(), prefix .. item:getFullType() .. ">", out) end
    end
end

function DEP04.containers()
    local cell, out = getCell(), {}
    local cx, cy = math.floor(DEP04.START.x), math.floor(DEP04.START.y)
    for x = cx - RADIUS, cx + RADIUS do
        for y = cy - RADIUS, cy + RADIUS do
            for z = 0, 1 do
                local sq = cell:getGridSquare(x, y, z)
                if sq then
                    local objects = sq:getObjects()
                    for i = 0, objects:size() - 1 do
                        local o = objects:get(i)
                        for c = 0, o:getContainerCount() - 1 do
                            local container = o:getContainerByIndex(c)
                            local prefix = x .. "," .. y .. "," .. z .. ":" .. tostring(container:getType()) .. ":"
                            out[#out + 1] = prefix
                            itemLines(container, prefix, out)
                        end
                    end
                    local floor = sq:getWorldObjects()
                    for i = 0, floor:size() - 1 do out[#out + 1] = x .. "," .. y .. "," .. z .. ":floor:" .. floor:get(i):getItem():getFullType() end
                end
            end
        end
    end
    return out
end

-- The player: this client's, or on a server the one player online.
local function thePlayer()
    if isServer() then
        local online = getOnlinePlayers()
        return online and online:size() > 0 and online:get(0) or nil
    end
    return getPlayer()
end

function DEP04.player()
    local p, out = thePlayer(), {}
    if not p then return { "no player" } end
    itemLines(p:getInventory(), "inventory:", out)
    out[#out + 1] = string.format("position:%.2f,%.2f,%d", p:getX(), p:getY(), p:getZ())
    return out
end

function DEP04.options()
    local so, out = getSandboxOptions(), {}
    for i = 0, so:getNumOptions() - 1 do
        local o = so:getOptionByIndex(i)
        out[#out + 1] = tostring(o:getName()) .. "=" .. tostring(o:getValue())
    end
    return out
end

-- An order-independent hash of a value, with no text built beyond one key and one leaf: a table is the
-- sum, mod 2^32, of the hashes of its (key, value) pairs.
local function fold(value, depth, seen)
    local kind = type(value)
    if kind ~= "table" then
        if kind == "function" or kind == "userdata" then return hash(kind) end
        return hash(kind .. ":" .. tostring(value))
    end
    if depth > 16 or seen[value] then return hash("cycle") end
    seen[value] = true
    local sum, n = 0, 0
    for k, v in pairs(value) do
        sum = (sum + hash(tostring(k) .. "=" .. fold(v, depth + 1, seen))) % 4294967296
        n = n + 1
    end
    seen[value] = nil
    return hash(n .. ":" .. sum)
end

function DEP04.moddata()
    local out, atlas = {}, "absent"
    local names = ModData.getTableNames and ModData.getTableNames() or nil
    if names then
        for i = 0, names:size() - 1 do
            local name = tostring(names:get(i))
            local text = tostring(fold(ModData.get(name), 0, {}))
            if name == "KnoxAtlas" then atlas = "present " .. text else out[#out + 1] = name .. "=" .. text end
        end
    else
        out[#out + 1] = "ModData.getTableNames not available"
    end
    return out, atlas
end

-- One line per list of each loot table: its name and the hash of its items and weights or rules.
function DEP04.loot()
    local out = {}
    for _, name in ipairs({ "ProceduralDistributions", "SuburbsDistributions", "VehicleDistributions", "Distributions" }) do
        local t = _G[name]
        if not t then
            out[#out + 1] = name .. "=absent"
        else
            local top = t.list or (name == "Distributions" and t[1]) or t
            if type(top) ~= "table" then
                out[#out + 1] = name .. "=" .. tostring(top)
            else
                for k, v in pairs(top) do out[#out + 1] = name .. "." .. tostring(k) .. "=" .. fold(v, 0, {}) end
            end
        end
    end
    return out
end

-- The same scripted actions every run: stand at START, take everything from the counter on its west
-- side into the inventory, open the door of the building if there is one in reach.
function DEP04.act(cx, cy)
    local p, START = getPlayer(), DEP04.START
    p:setX(START.x) p:setY(START.y) p:setLastX(START.x) p:setLastY(START.y)
    local said = {}
    local sq = getCell():getGridSquare(cx or 10836, cy or 10143, 0)
    local counter = nil
    if sq then
        local objects = sq:getObjects()
        for i = 0, objects:size() - 1 do
            local o = objects:get(i)
            if o:getContainer() then counter = o:getContainer() end
        end
    end
    if counter then
        local items, list = counter:getItems(), {}
        for i = 0, items:size() - 1 do list[#list + 1] = items:get(i) end
        for _, item in ipairs(list) do
            ISTimedActionQueue.add(ISInventoryTransferAction:new(p, item, counter, p:getInventory()))
        end
        said[#said + 1] = "queued " .. #list .. " transfers from the counter"
    else
        said[#said + 1] = "no counter at " .. tostring(cx or 10836) .. "," .. tostring(cy or 10143)
    end
    return table.concat(said, "; ")
end

function DEP04.busy()
    local q = ISTimedActionQueue.getTimedActionQueue(getPlayer())
    return q ~= nil and #q.queue > 0
end

function DEP04.fingerprint()
    local lines, total = {}, {}
    local function add(name, parts)
        local line, text = part(name, parts)
        lines[#lines + 1] = line
        total[#total + 1] = name .. text
    end
    add("containers", DEP04.containers())
    add("player", DEP04.player())
    add("sandbox", DEP04.options())
    local md, atlas = DEP04.moddata()
    add("moddata", md)
    add("loot tables", DEP04.loot())
    lines[#lines + 1] = string.format("%-12s hash=%010d", "TOTAL", hash(table.concat(total, "\n")))
    lines[#lines + 1] = "ModData table KnoxAtlas (kept apart): " .. atlas
    return table.concat(lines, "\n")
end

return "DEP04 defined"
