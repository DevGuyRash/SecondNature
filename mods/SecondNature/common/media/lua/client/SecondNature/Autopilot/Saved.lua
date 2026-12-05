-- What a survivor keeps across saves, in a client file per character and server (as Outdoors' ledger and Preferences
-- do), never sent: sending the player's mod data replaces the server's copy whole, which can roll back the game's own
-- Fitness and Strength decay timers and wipe other mods' keys. Values are also held in the player's local mod data, so
-- readers read them there; Saved.restore fills that from the file once per survivor, and adopts what an older version
-- left in the mod data.
local Saved = {}

Saved.file = "AutoMindful/saved.txt"
-- The keys kept in the file; the ones an older version left in the mod data are adopted. (The resume job has a file of its
-- own with a clock, Recovery.jobFile: it stays in the local mod data only.)
Saved.keys = {"AutoMindfulReceipt", "AutoMindfulKitchen", "AutoMindfulLeftovers", "AutoMindfulSetAside", "AutoMindfulRecovery", "AutoMindfulLoops", "AutoMindfulMechanics", "AutoMindfulRoam", "AutoMindfulTraps", "AutoMindfulGlass", "AutoMindfulGlassRound"}
local kept = {}
for _, key in ipairs(Saved.keys) do kept[key] = true end
local rows -- owner -> key -> encoded value, every survivor in the file
local restored = setmetatable({}, {__mode = "k"})

local function try(fn) local ok, value = pcall(fn); if ok then return value end end

local function ownerOf(player)
    local name = try(function() local d = player:getDescriptor(); return d:getForename() .. " " .. d:getSurname() end) or "?"
    local user = try(function() return player:getUsername() end) or ""
    local slot = tostring(try(function() return player:getPlayerNum() end) or 0)
    local where
    if isClient and try(isClient) == true then
        where = "mp:" .. tostring(try(getServerIP) or "") .. ":" .. tostring(try(getServerPort) or "")
    else
        where = "sp:" .. tostring(try(function() return getWorld():getWorld() end) or "") .. ":"
            .. tostring(try(function() return getCore():getGameMode() end) or "")
    end
    return (table.concat({where, user, name, slot}, "|"):gsub("[\t\r\n]", " "))
end

-- Plain values and tables of them, as one line of text.
local escapes = {["\\"] = "\\\\", ['"'] = '\\"', ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t"}
local function encode(value, depth)
    local kind = type(value)
    if kind == "number" then return tostring(value) end
    if kind == "boolean" then return value and "T" or "F" end
    if kind == "string" then return '"' .. value:gsub('[\\"\n\r\t]', escapes) .. '"' end
    if kind == "table" and (depth or 0) < 12 then
        local parts = {}
        for key, item in pairs(value) do
            local k, v = encode(key, 99), encode(item, (depth or 0) + 1)
            if k and v then parts[#parts + 1] = k .. "=" .. v end
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return nil
end

local unescapes = {n = "\n", r = "\r", t = "\t"}
local function decode(text)
    local at = 1
    local function value()
        local c = text:sub(at, at)
        if c == "T" then at = at + 1; return true end
        if c == "F" then at = at + 1; return false end
        if c == '"' then
            local out = {}
            at = at + 1
            while true do
                local ch = text:sub(at, at)
                if ch == "" then error("unterminated") end
                at = at + 1
                if ch == '"' then break end
                if ch == "\\" then
                    local next = text:sub(at, at)
                    at = at + 1
                    ch = unescapes[next] or next
                end
                out[#out + 1] = ch
            end
            return table.concat(out)
        end
        if c == "{" then
            local result = {}
            at = at + 1
            if text:sub(at, at) == "}" then at = at + 1; return result end
            while true do
                local k = value()
                if text:sub(at, at) ~= "=" then error("no =") end
                at = at + 1
                result[k] = value()
                local sep = text:sub(at, at)
                at = at + 1
                if sep == "}" then return result end
                if sep ~= "," then error("no ,") end
            end
        end
        local number = text:match("^[-+%d.eE]+", at)
        if not number or tonumber(number) == nil then error("bad value") end
        at = at + #number
        return tonumber(number)
    end
    local result = value()
    if at <= #text then error("trailing") end
    return result
end
Saved.encode, Saved.decode = encode, decode

local function load()
    if rows then return end
    rows = {}
    if not getFileReader then return end
    pcall(function()
        local reader = getFileReader(Saved.file, false)
        if not reader then return end
        -- A few hundred lines at most: a reader that never ends cannot hold the game.
        for _ = 1, 4096 do
            local line = reader:readLine()
            if not line then break end
            local owner, key, text = tostring(line):match("^([^\t]*)\t([^\t]*)\t(.*)$")
            if owner then
                rows[owner] = rows[owner] or {}
                rows[owner][key] = text
            end
        end
        reader:close()
    end)
end

local function write()
    if not getFileWriter then return end
    local lines = {}
    for owner, keys in pairs(rows) do
        for key, text in pairs(keys) do lines[#lines + 1] = owner .. "\t" .. key .. "\t" .. text end
    end
    table.sort(lines)
    pcall(function()
        local writer = getFileWriter(Saved.file, true, false)
        if not writer then return end
        writer:write(table.concat(lines, "\n") .. (#lines > 0 and "\n" or ""))
        writer:close()
    end)
end

local function store(player, key, value)
    if not kept[key] then return end
    load()
    local owner = ownerOf(player)
    local text = value ~= nil and encode(value) or nil
    local mine = rows[owner]
    if (mine and mine[key]) == text then return end
    if text then
        rows[owner] = mine or {}
        rows[owner][key] = text
    elseif mine then
        mine[key] = nil
    end
    write()
end

-- Once per survivor: what the file holds goes into the local mod data (the file wins), and a value an older version left
-- in the mod data is adopted into the file.
function Saved.restore(player)
    if restored[player] then return end
    restored[player] = true
    load()
    local data = player:getModData()
    local mine = rows[ownerOf(player)] or {}
    for key, text in pairs(mine) do
        local ok, value = pcall(decode, text)
        if ok then data[key] = value end
    end
    for _, key in ipairs(Saved.keys) do
        if mine[key] == nil and data[key] ~= nil then store(player, key, data[key]) end
    end
end

-- Returns false when nothing changed.
function Saved.set(player, key, value)
    local data = player:getModData()
    -- A table changed in place is still news; only a same plain value is not.
    if data[key] == value and type(value) ~= "table" then return false end
    data[key] = value
    store(player, key, value)
    return true
end

return Saved
