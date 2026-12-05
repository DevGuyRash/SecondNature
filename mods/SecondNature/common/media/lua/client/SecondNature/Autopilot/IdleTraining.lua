-- Which skills Autopilot may train when it has nothing else to do, and up to which level. Nothing is on until
-- the player ticks it. Kept in a client file (one line per skill: "reloading=7"), not in character data, so a
-- server never sees it. Only activities that are safe to run unattended are offered.
local IdleTraining = {}

IdleTraining.file = "AutoMindful/idle-training.txt"
local goals -- skill id -> goal level, read once

local function load()
    goals = {}
    if not getFileReader then return end
    pcall(function()
        local reader = getFileReader(IdleTraining.file, false)
        if not reader then return end
        -- A few dozen lines at most: a reader that never ends cannot hold the game.
        for _ = 1, 64 do
            local line = reader:readLine()
            if not line then break end
            local id, goal = tostring(line):match("^(%w+)=(%d+)$")
            goal = tonumber(goal)
            if id and goal and goal >= 1 and goal <= 10 then goals[id] = goal end
        end
        reader:close()
    end)
end

local function save()
    if not getFileWriter then return false end
    local lines = {}
    for id, goal in pairs(goals) do lines[#lines + 1] = id .. "=" .. goal end
    table.sort(lines)
    local ok = pcall(function()
        local writer = getFileWriter(IdleTraining.file, true, false)
        if not writer then return end
        writer:write(table.concat(lines, "\n") .. (#lines > 0 and "\n" or ""))
        writer:close()
    end)
    return ok
end

-- The level to train it to in idle time, or 0 when it is off.
function IdleTraining.goal(id)
    if not goals then load() end
    return goals[id] or 0
end

function IdleTraining.set(id, goal)
    if not goals then load() end
    goal = math.floor(tonumber(goal) or 0)
    goals[id] = goal >= 1 and math.min(goal, 10) or nil
    return save()
end

-- Read the file again (a test, or the file changed behind the game's back).
function IdleTraining.reload() goals = nil end

-- What the Settings list offers: every activity a plan can run that is safe unattended, in the registry's order.
function IdleTraining.offered()
    local Registry = require "SecondNature/Autopilot/Registry"
    local list = {}
    for _, entry in ipairs(Registry.all("training")) do
        if Registry.isPlannable(entry.id) and entry.unattended == true then list[#list + 1] = entry end
    end
    return list
end

-- What the player ticked, still offered, as {id, goal} in the same order.
function IdleTraining.chosen()
    local list = {}
    for _, entry in ipairs(IdleTraining.offered()) do
        local goal = IdleTraining.goal(entry.id)
        if goal > 0 then list[#list + 1] = {id = entry.id, goal = goal} end
    end
    return list
end

return IdleTraining
