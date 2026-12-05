-- Developer-only. The lab's REPL on a dedicated server (tools/lab.py lua --server): reads
-- atlaslab/cmd.txt in the server's own cache folder and answers in atlaslab/out-<id>.txt, as
-- AtlasLab.lua does on the client. It reads the server's state for a test (what a container holds on
-- the server, the server's ModData, its clock) and counts the commands clients send, so that a run with
-- and without KnoxAtlas on the client can be compared (DEP-04). Never shipped; does nothing off a server.
if not isServer() then return end

AtlasLabServer = AtlasLabServer or { lastId = nil, commands = {}, total = 0 }
local Lab = AtlasLabServer

local function slurp(name)
    local reader = getFileReader(name, false)
    if not reader then return nil end
    local lines = {}
    while true do
        local line = reader:readLine()
        if line == nil then break end
        lines[#lines + 1] = line
    end
    reader:close()
    return lines
end

local function show(value, depth, seen)
    local kind = type(value)
    if kind == "string" then return value end
    if kind ~= "table" then return tostring(value) end
    if seen[value] then return "<cycle>" end
    if depth > 4 then return "{...}" end
    seen[value] = true
    local parts, count = {}, 0
    for k, v in pairs(value) do
        count = count + 1
        if count > 200 then parts[#parts + 1] = "..." break end
        if type(v) ~= "function" then parts[#parts + 1] = tostring(k) .. "=" .. show(v, depth + 1, seen) end
    end
    seen[value] = nil
    return "{" .. table.concat(parts, ", ") .. "}"
end
Lab.show = function(v) return show(v, 0, {}) end

local function reply(id, text)
    local w = getFileWriter("atlaslab/out-" .. id .. ".txt", true, false)
    w:write(text .. "\n--end--")
    w:close()
end

Lab.polls = 0
function Lab.poll()
    Lab.polls = Lab.polls + 1
    local lines = slurp("atlaslab/cmd.txt")
    if not lines or #lines < 2 or lines[#lines] ~= "--end--" then return end
    local id = lines[1]
    if id == Lab.lastId then return end
    Lab.lastId = id
    local body = {}
    for i = 2, #lines - 1 do body[#body + 1] = lines[i] end
    local chunk, problem = loadstring(table.concat(body, "\n"), "labserver")
    if not chunk then reply(id, "COMPILE " .. tostring(problem)) return end
    local printed = {}
    Lab.out = function(...)
        local row = {}
        for i = 1, select("#", ...) do row[i] = Lab.show((select(i, ...))) end
        printed[#printed + 1] = table.concat(row, "\t")
    end
    local ok, a, b, c = pcall(chunk)
    local text = table.concat(printed, "\n")
    if not ok then text = text .. "\nERROR " .. tostring(a)
    elseif a ~= nil then text = text .. (text ~= "" and "\n" or "") .. Lab.show(a) .. (b ~= nil and ("\t" .. Lab.show(b)) or "") .. (c ~= nil and ("\t" .. Lab.show(c)) or "") end
    reply(id, text)
end

-- Every command a client sends to the server's Lua, by module and command: KnoxAtlas sends none.
Events.OnClientCommand.Add(function(module, command, player, args)
    local key = tostring(module) .. "." .. tostring(command)
    Lab.commands[key] = (Lab.commands[key] or 0) + 1
    Lab.total = Lab.total + 1
end)

local ticks = 0
Events.OnTick.Add(function()
    ticks = ticks + 1
    if ticks % 4 == 0 then Lab.poll() end
end)
-- The server pauses when no one is on it (PauseEmpty): asked whether its ticks still run then.
if Events.OnTickEvenPaused then Events.OnTickEvenPaused.Add(function() ticks = ticks + 1 if ticks % 8 == 0 then Lab.poll() end end) end
