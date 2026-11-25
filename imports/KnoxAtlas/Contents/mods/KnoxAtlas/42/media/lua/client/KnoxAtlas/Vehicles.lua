-- Where the player left vehicles, and what driving teaches about pace and fuel.
local Memory = require "KnoxAtlas/Memory"
local Route = require "KnoxAtlas/Route"
local Log = require "KnoxAtlas/Log"
local Snap = require "KnoxAtlas/Snap"
local Util = require "KnoxAtlas/Util"
local Vehicles = { fuel = {}, sample = nil }

local function title(v)
    local script = v:getScript()
    local name = script and script:getName() or v:getScriptName()
    return getTextOrNull("IGUI_VehicleName" .. name) or name
end

local function tank(v)
    local part = v:getPartById("GasTank")
    if not part then return nil end
    return part:getContainerContentAmount(), part:getContainerCapacity()
end

-- The key number is the one identity that is saved, synced and unique per car.
function Vehicles.describe(v)
    local fuel, capacity = tank(v)
    return { key = tostring(v:getKeyId()), script = v:getScriptName(), name = title(v), x = math.floor(v:getX()), y = math.floor(v:getY()),
        fuel = fuel, capacity = capacity, at = getGameTime():getWorldAgeHours() }
end

function Vehicles.remember(v, why)
    local described = Vehicles.describe(v)
    described.own = true
    local record = Memory.rememberVehicle(described)
    Log.info("vehicle", { what = "remembered", why = why, vehicle = Snap.vehicle(v), key = record.key })
    return record
end

function Vehicles.find(v) return Memory.vehicles[tostring(v:getKeyId())] end

-- Pace from real movement; fuel from real consumption over a decent distance.
function Vehicles.tick(player, now)
    local v = player:getVehicle()
    local x, y = player:getX(), player:getY()
    local last = Vehicles.sample
    local driving = v ~= nil and v:getDriver() == player
    Vehicles.sample = { x = x, y = y, t = now, v = v, driving = driving, speed = getGameSpeed() }
    if not last or last.v ~= v or last.speed ~= 1 or getGameSpeed() ~= 1 then Vehicles.run = nil return end
    local dt = (now - last.t) / 1000
    if dt <= 0 or dt > 3 then Vehicles.run = nil return end
    local moved = Util.dist(x, y, last.x, last.y)
    local rate = moved / dt
    if rate > 60 then Vehicles.run = nil return end -- teleport
    if rate > 0.6 then
        local slot = driving and "drive" or (not v and "walk" or nil)
        if slot then
            local weight = math.min(dt / 45, 0.2)
            Route.pace[slot] = Route.pace[slot] * (1 - weight) + rate * weight
            Route.paceDirty = true
        end
    end
    if not driving then Vehicles.run = nil return end
    local fuel = tank(v)
    if not fuel then return end
    local run = Vehicles.run
    if not run or run.v ~= v or fuel > run.fuel + 0.01 then
        Vehicles.run = { v = v, fuel = fuel, d = 0 }
        return
    end
    run.d = run.d + moved
    if run.d >= 250 and run.fuel - fuel > 0.05 then
        local per = (run.fuel - fuel) / run.d
        local script = v:getScriptName()
        local known = Vehicles.fuel[script]
        Vehicles.fuel[script] = known and (known * 0.7 + per * 0.3) or per
        Log.info("vehicle", { what = "fuel learned", script = script, tiles = Util.round(run.d), used = run.fuel - fuel, perTile = Vehicles.fuel[script] })
        Vehicles.run = { v = v, fuel = fuel, d = 0 }
        Route.paceDirty = true
    end
end

-- Tiles the current vehicle can still cover, or nil when nothing is known yet.
function Vehicles.range(player)
    local v = player:getVehicle()
    if not v then return nil end
    local fuel = tank(v)
    local per = Vehicles.fuel[v:getScriptName()]
    if not fuel or not per or per <= 0 then return nil end
    return fuel / per, fuel
end

return Vehicles
