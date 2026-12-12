-- Follow a visible player on foot. The leader is a live object, never a saved
-- position or a name to reacquire when another survivor joins.
local Actions = require "SecondNature/Core/Body/Actions"
local Body = require "SecondNature/Core/Body/Body"
local Control = require "SecondNature/Core/Body/Control"
local Players = require "SecondNature/Core/Body/Players"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Level = require "SecondNature/Core/Safety/Level"
local Threat = require "SecondNature/Core/Safety/Threat"
local Geom = require "SecondNature/Core/Lang/Geom"
local Safe = require "SecondNature/Core/Lang/Safe"
local Alerts = require "SecondNature/Autopilot/Alerts"
local Movement = require "SecondNature/Autopilot/Movement"

local Follow = {}
local jobs = {}
local STOP, RESUME, CATCH_UP = 1.6, 2.2, 5

local function eligible(body, other)
    return other and other ~= body.character and not other:isDead() and not other:getVehicle()
        and other:getSquare() and body.character:getSquare() and other:getSquare():getZ() == body.character:getSquare():getZ()
        and Players.visible(body, other)
end

function Follow.targets(player)
    local out, seen = {}, {}
    if not Safe.call(player, "isLocalPlayer") or player:isDead() or player:getVehicle() then return out end
    local body = Body.of(player)
    local function add(other)
        if not seen[other] and eligible(body, other) then
            seen[other] = true
            local name = Safe.call(other, "getDisplayName") or Safe.call(other, "getUsername")
            out[#out + 1] = {player = other, name = name or ("Player " .. tostring(other:getPlayerNum() + 1))}
        end
    end
    for localBody in Body.locals() do add(localBody.character) end
    if isClient() then for other in Players.others(player) do add(other) end end
    local counts = {}
    for _, row in ipairs(out) do counts[row.name] = (counts[row.name] or 0) + 1 end
    for _, row in ipairs(out) do
        if counts[row.name] > 1 then
            local user = Safe.call(row.player, "getUsername")
            local id = row.player:isLocalPlayer() and row.player:getPlayerNum() + 1 or Safe.call(row.player, "getOnlineID")
            row.name = row.name .. " (" .. tostring(user or id) .. ")"
        end
    end
    return out
end

function Follow.active(player)
    local job = jobs[player]
    return job and job.name
end

function Follow.stop(player)
    local job = jobs[player]
    if not job then return false end
    if Control.owner(job.body) == job.claim and job.claim.priority == Control.PRIORITY.jobs then Control.release(job.body, "autopilot") end
    jobs[player] = nil
    return true, "Stopped following " .. job.name .. "."
end

function Follow.clear()
    for player in pairs(jobs) do Follow.stop(player) end
end

local function interrupted(body)
    local player = body.character
    return player:isDead() or player:isAsleep() or Movement.interrupted(player, true) or player:pressedAim()
        or player:isAttacking() or Movement.blocked(player) or player:hasTimedActions()
        or Actions.nativeBusy(body) or Threat.level(body) >= Level.THREAT
end

function Follow.start(player, leader)
    local target
    for _, row in ipairs(Follow.targets(player)) do if row.player == leader then target = row end end
    if not target then return false, "Choose a nearby player on foot." end
    local body = Body.of(player)
    local state = require("SecondNature/Autopilot/Controller").stateFor(player)
    if state.active or state.switchTo or state.releasePending or interrupted(body) then return false, "Wait until you are free and safe." end
    Follow.stop(player)
    local owner = Control.owner(body)
    if owner and owner.module ~= "autopilot" then return false, "Another job is active." end
    local ok, claim = Control.claim(body, "autopilot", "jobs", "Following " .. target.name, {ttlMs = 1000})
    if not ok then return false, "Another job is active." end
    jobs[player] = {body = body, leader = leader, name = target.name, claim = claim}
    return true, "Following " .. target.name .. ". Move or aim to stop."
end

-- Check the tile ahead and both edges at a diagonal. Never steer through a
-- closed door, fire or a missing floor in pursuit of a moving target.
local function openAhead(player, dx, dy, distance)
    local x, y = math.floor(player:getX() + dx / distance), math.floor(player:getY() + dy / distance)
    local here = player:getSquare()
    local sx, sy, z = here:getX(), here:getY(), here:getZ()
    if x == sx and y == sy then return true end
    local cell = getCell()
    if sx ~= x and sy ~= y and (not Movement.open(here, cell:getGridSquare(x, sy, z), true)
        or not Movement.open(here, cell:getGridSquare(sx, y, z), true)) then return false end
    return Movement.open(here, cell:getGridSquare(x, y, z), true)
end

local function step(player, job, busy)
    local body, other = job.body, job.leader
    if busy or getSpecificPlayer(body.num) ~= player or Control.owner(body) ~= job.claim
            or job.claim.priority ~= Control.PRIORITY.jobs or interrupted(body) or other:isDead() or other:getVehicle() then return false end
    local now = Clock.wallMs()
    if not job.checked or now - job.checked >= 500 then
        local found = false
        if other:isLocalPlayer() then found = getSpecificPlayer(other:getPlayerNum()) == other
        else for p in Players.others(player) do if p == other then found = true; break end end end
        if not found then return false end
        job.checked = now
    end
    if not eligible(body, other) then
        -- Stop moving the instant we lose sight. Brief occlusions need no new command.
        job.lost = job.lost or now
        job.movingAt = nil
        return now - job.lost < 2500 and Control.stop(body, "autopilot")
    end
    job.lost = nil
    local dx, dy = other:getX() - player:getX(), other:getY() - player:getY()
    local distance = Geom.hypot(dx, dy)
    if distance <= STOP or not job.walking and distance < RESUME then
        job.walking, job.movingAt = nil, nil
        return Control.stop(body, "autopilot")
    end
    if not openAhead(player, dx, dy, distance) then return false end
    if not job.movingAt or Geom.dist2(job.x, job.y, player:getX(), player:getY()) > 0.04 then
        job.x, job.y, job.movingAt = player:getX(), player:getY(), now
    elseif now - job.movingAt > 2000 then return false end
    job.walking = true
    if job.rest then job.rest = Movement.resting(player, true) else job.rest = Movement.tiredNow(player, true) end
    local gait = "walk"
    if not job.rest and not player:isSneaking() then
        if other:isSprinting() then gait = "sprint"
        elseif other:isRunning() or distance > CATCH_UP then gait = "run" end
    end
    return Control.move(body, "autopilot", {dx = dx, dy = dy}) and Control.gait(body, "autopilot", gait, true)
end

function Follow.update(player, busy)
    local job = jobs[player]
    if job and not require("SecondNature/Core/Runtime/Log").guard("autopilot.follow", step, player, job, busy) then
        local _, message = Follow.stop(player)
        if not busy and not player:isDead() then Alerts.notice(player, "Follow", message) end
    end
end

return Follow
