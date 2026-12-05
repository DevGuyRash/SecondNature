-- Where the player left vehicles, and what driving teaches about pace and fuel.
local Memory = require "SecondNature/Map/Memory"
local Route = require "SecondNature/Map/Route"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Travel = require "SecondNature/Map/Travel"
local Roads = require "SecondNature/Map/Roads"
local Fuel = require "SecondNature/Map/Fuel"
local Vehicles = { fuel = {}, sample = nil,
    -- The class of the road under the car (Travel.roadClass) as the look at the moment `roadAt` (the clock of the tick) found it; nil
    -- when the player is not driving, no road was found, the look was cut short (Roads.UNDER_CAP), or the game was not at its
    -- normal speed, a tick was late or the car jumped: the road is then not known. Distance driven is credited to the class only
    -- by a look made in that very tick (a car going slower than the pace the road pace learns at is not looked at: unknown).
    road = nil, roadAt = nil,
    -- The number of the drive: a new one begins when the car moves after the player left it or after it stood still for STOP
    -- seconds (`stood` is how long it has). A fuel sample is of the drive it ends in; a road class counts drives, not samples.
    driveNo = 0, stood = nil,
    -- The priced route of the last call of assess and what it was made for, so that a call that finds the same asks nothing again.
    priced = nil }
-- A stop is a pause of two minutes of the clock at the normal game speed, which is about half an hour of game time on the default
-- day of 90 minutes (a day is 24 game hours in 90 real minutes, so a real second is 16 game seconds). A refuel, a look through a
-- building, a talk are that long; a red light, a queue or a stop to look at the map are not, and one trip with a few of those is
-- one drive. (Time at other game speeds is not counted: nothing is learned there.)
Vehicles.STOP = 120

-- A fuel run begun: from what the tank holds now, with the distance driven on each class of road kept beside the whole.
local function newRun(v, fuel, context)
    return { v = v, fuel = fuel, d = 0, context = context, still = 0, byRoad = {} }
end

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
    log:event("vehicle", { what = "remembered", why = why, vehicle = Log.describe.vehicle(v), key = record.key })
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
    if not driving then Vehicles.road, Vehicles.roadAt, Vehicles.stood = nil, nil, Vehicles.STOP end
    -- Nothing is known of the road after a break in the watching: another vehicle, another game speed, a late tick, a jump.
    if not last or last.v ~= v or last.speed ~= 1 or getGameSpeed() ~= 1 then Vehicles.run, Vehicles.road, Vehicles.roadAt = nil, nil, nil return end
    local dt = (now - last.t) / 1000
    if dt <= 0 or dt > 3 then Vehicles.run, Vehicles.road, Vehicles.roadAt = nil, nil, nil return end
    local moved = Geom.dist(x, y, last.x, last.y)
    local rate = moved / dt
    if rate > 60 then Vehicles.run, Vehicles.road, Vehicles.roadAt = nil, nil, nil return end -- teleport
    if driving then
        if rate > 0.6 then
            if (Vehicles.stood or Vehicles.STOP) >= Vehicles.STOP then
                -- A new drive does not go on from the distance of the last: a run begun in it counts only what is driven in it.
                Vehicles.driveNo = Vehicles.driveNo + 1
                Vehicles.run = nil
            end
            Vehicles.stood = 0
        else
            Vehicles.stood = (Vehicles.stood or 0) + dt
        end
    end
    if rate > 0.6 then
        local slot = driving and "drive" or (not v and "walk" or nil)
        if slot then
            local weight = math.min(dt / 45, 0.2)
            -- The driving pace is in the units the estimate divides by (Route.timeOf): tiles as the time takes
            -- them, so a sample's distance counts for REFERENCE_SPEED / Roads.speed of the road under the car, and
            -- as it is off any road. Walking is plain distance, as the estimate counts it.
            local sample, skip = rate, false
            -- Found again below; where no road is found, or the look is cut short, the road is not known.
            if slot == "drive" then Vehicles.road, Vehicles.roadAt = nil, now end
            if slot == "drive" and Roads.ready then
                local edge, seg, capped = Roads.under(x, y, 12, Vehicles.hint)
                if capped then
                    -- The look was cut short by the cap (Roads.UNDER_CAP), so a road found may not be the nearest and none
                    -- found may be there: the sample is not used for the road pace, neither learned as plain nor counted,
                    -- candidate or not. Said now and then.
                    skip = true
                    -- (The road found, if any, is kept only as where to start the next look. A look that is cut short never confirms
                    -- it, so where the cap is reached every time (more than Roads.UNDER_CAP segments of a stretch in the cells about
                    -- the car) no sample is used for the road pace: the road pace does not learn in so dense a place, as the
                    -- CHANGELOG says; the plain pace does.)
                    Vehicles.hint = edge and { edge = edge, seg = seg, confirmed = false } or nil
                    Vehicles.capped = (Vehicles.capped or 0) + 1
                    if Vehicles.capped == 1 or Vehicles.capped % 100 == 0 then
                        log:event("vehicle", { what = "road under the car not found within the cap", capped = Vehicles.capped, cap = Roads.UNDER_CAP, why = "the sample is not used for the road pace" })
                    end
                elseif edge then
                    -- A full look found it: confirmed, so the next look may start and end there.
                    Vehicles.hint = { edge = edge, seg = seg, confirmed = true }
                    sample = rate * Roads.REFERENCE_SPEED / Roads.speed(edge.street)
                    Vehicles.road = Travel.roadClass(Roads.speed(edge.street))
                else
                    Vehicles.hint = nil
                end
            end
            if slot == "drive" then
                -- The plain pace an older version reads, learned as it was, whatever the road.
                Route.pace.plain = Route.pace.plain * (1 - weight) + rate * weight
            end
            if not skip then
                Route.pace[slot] = Route.pace[slot] * (1 - weight) + sample * weight
                -- What is left of the prior's share (Route.PRIOR_MAX).
                if slot == "drive" then Route.pace.prior = Route.pace.prior * (1 - weight) end
            end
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
        Vehicles.run = newRun(v, fuel, context)
        return
    end
    -- Fuel gone while standing still (taken out, a leak), added up over the run, is not
    -- driving: past a trace, start over from here.
    if moved < 0.2 then run.stillLoss = (run.stillLoss or 0) + math.max(0, (run.last or run.fuel) - fuel) end
    if (run.stillLoss or 0) > 0.01 then
        log:event("vehicle", { what = "fuel gone standing still", used = run.stillLoss, why = "not learned: a leak or siphon is not driving" })
        Vehicles.run = newRun(v, fuel, context)
        return
    end
    run.last = fuel
    run.d = run.d + moved
    -- Where it was driven: the class of the road found by a look made in this tick; movement with no look (too slow for one), no
    -- road found or a look cut short is not counted for any class, so it counts against every class's share of the run.
    if Vehicles.road and Vehicles.roadAt == now then run.byRoad[Vehicles.road] = (run.byRoad[Vehicles.road] or 0) + moved end
    -- Enough distance and fuel that the gauge's steps do not decide the answer.
    if run.d >= 250 and run.fuel - fuel > 0.05 then
        local per = (run.fuel - fuel) / run.d
        -- Towing or loaded samples stay in their own context; the vehicle alone learns only
        -- from driving alone.
        local s = Travel.addFuel(context, per)
        -- Also in the class of road it was driven on, when one road class carried at least ROAD_SHARE (four fifths) of it, the
        -- stretches with no road found or no look counting against it: a run over several classes, or with more than a fifth
        -- of it unknown, is of the vehicle context only.
        local class = Travel.dominantRoad(run.byRoad, run.d)
        local r, gone = nil, nil
        if class then r, gone = Travel.RoadFuel.add(context, class, run.fuel - fuel, run.d, Vehicles.driveNo) end
        log:event("vehicle", { what = "fuel learned", context = context, tiles = Num.round(run.d), used = run.fuel - fuel, perTile = per, samples = s and s.n, mean = s and s.mean,
            road = class or "mixed or not known", roadDrives = r and r.n, drive = Vehicles.driveNo })
        if gone then log:event("vehicle", { what = "road fuel statistics let go", key = gone, why = "the store holds " .. Travel.ROAD_CONTEXTS .. " and this is the least recently learned" }) end
        Vehicles.run = newRun(v, fuel, context)
        Route.paceDirty = true
    end
end

-- The rest of the route priced by its roads (Travel.priceRoute over Route.mix), or nil. Asked for every frame the panels draw, so it
-- is worked out again only when what it rests on changed: the route (its version, its legs and whether they are weighed), the
-- distance to go to within 5 tiles, the fuel statistics (Travel.version, bumped by every sample and load) and the context.
function Vehicles.price(context, base, from, tiles)
    local c = Vehicles.priced
    local legs, done = Route.legs, not Route.working()
    local at = math.floor((tiles or 0) / 5)
    if c and c.version == Route.version and c.fuel == Travel.version and c.context == context and c.from == from and c.leg1 == legs[1]
        and c.count == #legs and c.done == done and c.at == at then
        return c.result
    end
    local result = nil
    if done and tiles and tiles > 0 then result = Travel.priceRoute(context, base, Route.mix(Travel.roadClass, tiles)) end
    Vehicles.priced = { version = Route.version, fuel = Travel.version, context = context, from = from, leg1 = legs[1], count = #legs, done = done, at = at, result = result }
    return result
end

-- What the rest of the route needs in fuel against what the tank of the vehicle the player is in
-- holds (Fuel.assess), from the rate learned for this vehicle in this context. nil when the player
-- is in no vehicle. `tiles` is the distance still to go.
function Vehicles.assess(player, tiles)
    local v = player and player:getVehicle()
    if not v then return nil end
    local fuel, capacity = tank(v)
    local state = Vehicles.state(v)
    local script = v:getScriptName()
    -- What it tows is part of the context.
    local towing = state.towing and state.trailer or false
    local input = { tiles = tiles, tank = fuel, capacity = capacity, min = Travel.MIN, towing = state.towing or false, n = 0,
        -- A leg still being worked out is a placeholder: the distance is not final.
        working = Route.working() }
    local s, from = Travel.fuelFor(script, towing, state.load)
    if s and s.mean > 0 then
        input.n, input.mean, input.from = s.n, s.mean, from
        input.sd = s.n >= Travel.MIN and Travel.sd(s) or nil
        -- The rest of the route priced by its own roads (TEL-05): each class of road at its own rate once it has enough separate
        -- drives, the context's rate for the rest; the weights are the distance still to go on each class. Where the route has
        -- not been worked out into legs there is no mix, and the context's rate stands.
        local priced = Vehicles.price(Travel.context(script, towing, state.load), s, from, tiles)
        if priced then
            input.mean, input.sd, input.scope = priced.mean, priced.sd, priced
        end
        -- The vehicle alone stands in for a context with too few drives: learned without this load.
        input.other = from == "vehicle" and Travel.context(script, towing, state.load) ~= script
    elseif not s then
        local own = Travel.fuel[Travel.context(script, towing, state.load)]
        input.n = own and own.n or 0
        -- From before the statistics were kept: one figure, no spread, and never for towing.
        local per = Vehicles.fuel[script]
        if not state.towing and per and per > 0 then input.n, input.mean, input.from = nil, per, "legacy" end
    else
        input.n = s.n
    end
    return Fuel.assess(input)
end

-- The vehicle the player is in and how full its tank is, to the nearest per cent: what changes
-- when the vehicle changes or is refuelled, for the panels that say what the fuel needs.
function Vehicles.stamp(player)
    local v = player and player:getVehicle()
    if not v then return "" end
    local fuel, capacity = tank(v)
    return tostring(v:getKeyId()) .. ":" .. ((fuel and capacity and capacity > 0) and tostring(Num.round(fuel / capacity * 100)) or "?") 
end

-- The distance still to go on the route, in tiles: what is left while it is followed, else all of it.
function Vehicles.tilesToGo()
    local left = Route.remaining and Route.remaining() or nil
    return left or Route.length or 0
end

return Vehicles
