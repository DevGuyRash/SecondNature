-- Files as the former Autopilot (Second Nature 0.32 and earlier) wrote them: the writers below are those versions' own code,
-- copied as it was (Saved.lua, Preferences.saveGeometry, HudSettings.save, IdleTraining.save, Rejoin.save, Shelter.saveNote,
-- Recovery.writeJobFile, Outdoors' commit), so a file here is what a player's disk holds. Only the file names and the
-- places their state came from (arguments) are parameters.
local F = {}

-- Saved.lua ---------------------------------------------------------------------------------------------------------
local function try(fn) local ok, value = pcall(fn); if ok then return value end end

function F.ownerOf(player)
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

-- rows: owner -> key -> value
function F.writeSaved(file, rows)
    local lines = {}
    for owner, keys in pairs(rows) do
        for key, value in pairs(keys) do lines[#lines + 1] = owner .. "\t" .. key .. "\t" .. encode(value) end
    end
    table.sort(lines)
    local writer = getFileWriter(file, true, false)
    writer:write(table.concat(lines, "\n") .. (#lines > 0 and "\n" or ""))
    writer:close()
end

-- Preferences.saveGeometry
function F.writeGeometry(file, geometry)
    local function field(n) return n and string.format("%d", n) or "-" end
    local writer = getFileWriter(file, true, false)
    writer:write(table.concat({"2", field(geometry.x), field(geometry.y), field(geometry.width), field(geometry.height),
        geometry.mini and "1" or "0"}, " ") .. "\n")
    writer:close()
end

-- HudSettings.save
function F.writeHud(file, store)
    local keys = {}
    for key in pairs(store) do keys[#keys + 1] = key end
    table.sort(keys)
    local writer = getFileWriter(file, true, false)
    for _, key in ipairs(keys) do writer:write(key .. "=" .. tostring(store[key]) .. "\n") end
    writer:close()
end

-- IdleTraining.save
function F.writeIdle(file, goals)
    local lines = {}
    for id, goal in pairs(goals) do lines[#lines + 1] = id .. "=" .. goal end
    table.sort(lines)
    local writer = getFileWriter(file, true, false)
    writer:write(table.concat(lines, "\n") .. (#lines > 0 and "\n" or ""))
    writer:close()
end

-- Rejoin.save
local REJOIN_KEYS = {"ip", "port", "name", "user", "tries", "since", "last", "newCharacter", "held", "told", "goNow", "pip", "pport", "pname", "puser", "pauto", "pat", "pok", "joinedAuto", "dropped", "wfail", "wmod"}
function F.writeRejoin(file, data)
    local writer = getFileWriter(file, true, false)
    for _, key in ipairs(REJOIN_KEYS) do
        local value = data[key]
        if value ~= nil and value ~= "" then writer:write(key .. "=" .. tostring(value):gsub("[\r\n]", " ") .. "\n") end
    end
    writer:close()
end

-- Shelter.saveNote
function F.writeShelter(file, note)
    local writer = getFileWriter(file, true, false)
    for _, key in ipairs({"who", "at", "why", "doing"}) do
        if note[key] and note[key] ~= "" then writer:write(key .. "=" .. tostring(note[key]):gsub("[\r\n]", " ") .. "\n") end
    end
    writer:close()
end

-- Recovery.writeJobFile
function F.writeResume(file, owner, job, at, hours)
    local writer = getFileWriter(file, true, false)
    writer:write("owner=" .. owner .. "\n" .. "job=" .. (job or "") .. "\n" .. "at=" .. tostring(at) .. "\n"
        .. "hours=" .. string.format("%.3f", hours) .. "\n")
    writer:close()
end

-- Outdoors' commit: the file's lines for one owner
local function field(value) if value == nil then return "-" end return (tostring(value):gsub("[\t\r\n]", " ")) end
function F.writeOpened(file, owner, ledger, seconds)
    local keep = {}
    keep[#keep + 1] = table.concat({owner, "T", field(seconds or 0)}, "\t")
    for _, d in ipairs(ledger.doors) do
        keep[#keep + 1] = table.concat({owner, "D", d.key, d.ax, d.ay, d.bx, d.by, d.z, d.hx, d.hy, field(d.hours), field(d.tag)}, "\t")
    end
    for _, c in ipairs(ledger.cars) do
        keep[#keep + 1] = table.concat({owner, "C", c.script, c.door, c.x, c.y, c.z, field(c.hours), field(c.keyId), "-"}, "\t")
    end
    local writer = getFileWriter(file, true, false)
    writer:write(table.concat(keep, "\n") .. "\n")
    writer:close()
end

return F
