-- Developer-only. Lets tools/lab.py run Lua inside a disposable game and starts
-- a world without driving the menus. This mod is never part of the package.
AtlasLab = AtlasLab or { lastId = nil, launched = false }
local Lab = AtlasLab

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

local ticks = 0
function Lab.poll()
    ticks = ticks + 1
    if ticks % 4 ~= 0 then return end
    local lines = slurp("atlaslab/cmd.txt")
    if not lines or #lines < 2 or lines[#lines] ~= "--end--" then return end
    local id = lines[1]
    if id == Lab.lastId then return end
    Lab.lastId = id
    local body = {}
    for i = 2, #lines - 1 do body[#body + 1] = lines[i] end
    local chunk, problem = loadstring(table.concat(body, "\n"), "lab")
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

-- For lab/drive.py: while Lab.telemetry is set, the car's state is written to atlaslab/veh.txt once a game
-- tick (a REPL call is answered only every fourth tick, too slow to steer by at the frame rate of a
-- two-core lab). One line: tick, clock in ms, x, y, forward x, forward y, km/h, steering, paused (0/1),
-- then "--end--". The driver only reads it; the car is driven by real key presses.
local forward
local function writeVehicle()
    local p = getPlayer()
    local v = p and p:getVehicle()
    local text
    if v then
        local fx, fy = 0, 0
        pcall(function()
            forward = forward or Vector3f.new()
            v:getForwardVector(forward)
            fx, fy = forward:x(), forward:z()
        end)
        local steer = 0
        pcall(function() steer = v:getCurrentSteering() end)
        text = table.concat({ Lab.ticks or 0, getTimestampMs(), v:getX(), v:getY(), fx, fy, v:getCurrentSpeedKmHour(), steer, isGamePaused() and 1 or 0 }, "\t")
    else
        text = "none"
    end
    local w = getFileWriter("atlaslab/veh.txt", true, false)
    w:write(text .. "\n--end--")
    w:close()
end
Events.OnTick.Add(function()
    Lab.ticks = (Lab.ticks or 0) + 1
    if Lab.telemetry then writeVehicle() end
end)

local function newGame()
    if Lab.launched then return end
    Lab.launched = true
    local config = slurp("atlaslab/start.txt") or {}
    local loc = { x = tonumber(config[1]) or 10835, y = tonumber(config[2]) or 10144, z = tonumber(config[3]) or 0 }
    Lab.loc = loc
    SandboxVars.Zombies = tonumber(config[4]) or 6
    SandboxVars.CarSpawnRate = 5
    getWorld():setMap("Muldraugh, KY")
    Lab.world = "AtlasLab" .. tostring(ZombRand(1000000))
    selectedDebugScenario = { startLoc = loc, setSandbox = function() end, onStart = function() end }
    -- Without this the save records no mods and loads without them next time.
    ActiveMods.getById("currentGame"):copyFrom(ActiveMods.getById("default"))
    createWorld(Lab.world)
    GameWindow.doRenderEvent(false)
    Events.OnNewGame.Add(function()
        pcall(function()
            CharacterCreationMain.instance:randomGenericOutfit()
            getPlayer():setDescriptor(MainScreen.instance.desc)
            getPlayer():Dressup(MainScreen.instance.desc)
        end)
        -- These two do nothing outside debug mode (PlayerCheats.isCheatAllowed): the lab's player can die (docs/developing.md).
        getPlayer():setGodMod(true)
        getPlayer():setInvisible(true)
    end)
    forceChangeState(LoadingQueueState.new())
end

-- Multiplayer: connect with a throwaway account and take the default spawn.
local function join(config)
    if not Lab.connecting then
        Lab.connecting = true
        ConnectToServer.instance:connect(MainScreen.instance.bottomPanel, "", config[1], config[2], "127.0.0.1", "", config[3], "", false, true, 1)
    elseif Lab.connected and not Lab.joined and not checkSavePlayerExists() then
        Lab.joined = true
        MapSpawnSelect.instance:useDefaultSpawnRegion()
        MapSpawnSelect.instance:setVisible(false)
        CharacterCreationMain.instance:randomGenericOutfit()
        CharacterCreationMain.instance:initPlayer()
        GameWindow.doRenderEvent(false)
        forceChangeState(LoadingQueueState.new())
    end
end
Events.OnConnected.Add(function() Lab.connected = true end)

local menuTicks = 0
local function menuTick()
    Lab.poll()
    menuTicks = menuTicks + 1
    local config = slurp("atlaslab/start.txt")
    local server = slurp("atlaslab/connect.txt")
    if server then
        if menuTicks > 60 then join(server) end
        return
    end
    if config and menuTicks > 60 then newGame() end
    if not config and not Lab.launched and menuTicks > 60 and slurp("atlaslab/continue.txt") then
        Lab.launched = true
        local latest = getLatestSave()
        if latest and latest[1] then MainScreen.continueLatestSave(latest[2], latest[1]) end
    end
end

Events.OnFETick.Add(menuTick)
Events.OnTickEvenPaused.Add(Lab.poll)
