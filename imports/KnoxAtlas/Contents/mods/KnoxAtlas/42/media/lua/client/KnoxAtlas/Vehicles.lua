-- Where the player left vehicles, and what driving teaches about pace and fuel.
local Memory = require "KnoxAtlas/Memory"
local Route = require "KnoxAtlas/Route"
local Log = require "KnoxAtlas/Log"
local Snap = require "KnoxAtlas/Snap"
local Util = require "KnoxAtlas/Util"
local Travel = require "KnoxAtlas/Travel"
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

-- What can be read of a vehicle now (PRD 13): the engine's and the worst tire's
-- condition, whether it tows, and the weight it carries. A part the vehicle does not have,
-- or a value that cannot be read, is nil: not known, not zero.
local cached = { v = nil, at = 0, state = nil }
-- Read at most every ten seconds per vehicle: walking its parts is not free.
function Vehicles.state(v)
    local now = getTimestampMs()
    -- What it tows is checked every time (cheap): hitching a trailer is a new context at once.
    local trailer = v:getVehicleTowing()
    local towing = trailer and trailer:getScriptName() or nil
    if cached.v == v and now - cached.at < 10000 and cached.state.trailer == towing then return cached.state end
    local s = Vehicles.read(v)
    cached.v, cached.at, cached.state = v, now, s
    return s
end

function Vehicles.read(v)
    local trailer = v:getVehicleTowing()
    local out = { towing = trailer ~= nil, towed = v:getVehicleTowedBy() ~= nil, trailer = trailer and trailer:getScriptName() or nil }
    local engine = v:getPartById("Engine")
    out.engine = engine and engine:getCondition() or nil
    for _, id in ipairs({ "TireFrontLeft", "TireFrontRight", "TireRearLeft", "TireRearRight" }) do
        local tire = v:getPartById(id)
        local c = tire and tire:getInventoryItem() and tire:getCondition() or nil
        if c and (not out.tire or c < out.tire) then out.tire = c end
    end
    local load, read = 0, false
    for i = 0, v:getPartCount() - 1 do
        local part = v:getPartByIndex(i)
        local box = part and part:getItemContainer()
        if box then load, read = load + box:getContentsWeight(), true end
    end
    out.load = read and load or nil
    return out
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
    -- Only fuel burnt by driving is learned from: a refill, a change of vehicle or of what
    -- it tows, or fuel gone while standing still (a leak, a siphon) starts over.
    local state = Vehicles.state(v)
    -- What it tows is part of the context: another trailer is another context.
    local context = Travel.context(v:getScriptName(), state.towing and state.trailer or false, state.load)
    if not run or run.v ~= v or fuel > run.fuel + 0.01 or run.context ~= context then
        Vehicles.run = { v = v, fuel = fuel, d = 0, context = context, still = 0 }
        return
    end
    -- Fuel gone while standing still (taken out, a leak), added up over the run, is not
    -- driving: past a trace, start over from here.
    if moved < 0.2 then run.stillLoss = (run.stillLoss or 0) + math.max(0, (run.last or run.fuel) - fuel) end
    if (run.stillLoss or 0) > 0.01 then
        Log.info("vehicle", { what = "fuel gone standing still", used = run.stillLoss, why = "not learned: a leak or siphon is not driving" })
        Vehicles.run = { v = v, fuel = fuel, d = 0, context = context, still = 0 }
        return
    end
    run.last = fuel
    run.d = run.d + moved
    -- Enough distance and fuel that the gauge's steps do not decide the answer.
    if run.d >= 250 and run.fuel - fuel > 0.05 then
        local per = (run.fuel - fuel) / run.d
        -- Towing or loaded samples stay in their own context; the vehicle alone learns only
        -- from driving alone.
        local s = Travel.addFuel(context, per)
        Log.info("vehicle", { what = "fuel learned", context = context, tiles = Util.round(run.d), used = run.fuel - fuel, perTile = per, samples = s and s.n, mean = s and s.mean })
        Vehicles.run = { v = v, fuel = fuel, d = 0, context = context, still = 0 }
        Route.paceDirty = true
    end
end

-- Tiles the current vehicle can still cover, or nil when nothing is known yet; with
-- enough drives also a low and high end, from the spread of what was learned.
function Vehicles.range(player)
    local v = player:getVehicle()
    if not v then return nil end
    local fuel = tank(v)
    if not fuel then return nil end
    local state = Vehicles.state(v)
    local s = Travel.fuelFor(v:getScriptName(), state.towing and state.trailer or false, state.load)
    if not s then
        -- From before the statistics were kept: one figure, no spread, and never for towing.
        if state.towing then return nil end
        local per = Vehicles.fuel[v:getScriptName()]
        if not per or per <= 0 then return nil end
        return fuel / per, fuel
    end
    local est, lo, hi = Travel.range(fuel, s)
    return est, fuel, lo, hi
end

return Vehicles
