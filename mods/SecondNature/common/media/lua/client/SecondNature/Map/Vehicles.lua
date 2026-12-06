-- Where the player left vehicles, and what driving teaches about pace and fuel.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Memory = require "SecondNature/Core/World/Memory"
local Cars = require "SecondNature/Core/World/Vehicles"
local Route = require "SecondNature/Map/Route"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Geom = require "SecondNature/Core/Lang/Geom"
local Num = require "SecondNature/Core/Lang/Num"
local Travel = require "SecondNature/Map/Travel"
local Roads = require "SecondNature/Map/Roads"
local Fuel = require "SecondNature/Map/Fuel"
local Body = require "SecondNature/Core/Body/Body"
-- What the watching of a drive keeps is kept for each local player (`drives[num]`, see `driveOf`), so two players driving on one
-- screen do not read each other's samples:
--   sample  where the player was at the last look, and in which vehicle and at what game speed
--   road    the class of the road under the car (Travel.roadClass) as the look at the moment `roadAt` (the clock of the tick) found
--           it; nil when the player is not driving, no road was found, the look was cut short (Roads.UNDER_CAP), or the game was
--           not at its normal speed, a tick was late or the car jumped: the road is then not known. Distance driven is credited
--           to the class only by a look made in that very tick (a car going slower than the pace the road pace learns at is not
--           looked at: unknown)
--   stood   how long (seconds) the car has stood still, for the number of the drive
--   run     the fuel run begun, hint the last road found, capped how often the look was cut short
-- `driveNo` is the number of the latest drive of any player: a new one begins when the car moves after the player left it or after
-- it stood still for STOP seconds. A fuel sample is of the drive it ends in (`drive` of the player's state); a road class counts
-- drives, not samples.
local Vehicles = { fuel = {}, sample = nil, driveNo = 0,
    -- The priced route of the last call of assess and what it was made for, so that a call that finds the same asks nothing again.
    priced = nil }
local drives = {}

-- The player's drive state, made when first asked for (split screen: one for each local player).
local function driveOf(num)
    local d = drives[num]
    if not d then
        d = { drive = 0 }
        drives[num] = d
    end
    return d
end

-- The drive state of a player (a body, or a character), for others that read what it learned (the last look at it).
function Vehicles.sampleOf(who)
    local body = type(who) == "table" and who or Body.of(who)
    local d = body and drives[body.num]
    return d and d.sample or nil
end

-- Everything the watching keeps for a player (`road`, `stood`, `run`, `hint`...: see the top of the file), or nil before the first
-- look. For the log's sake and for tests.
function Vehicles.stateOf(who)
    local body = type(who) == "table" and who or Body.of(who)
    return body and drives[body.num] or nil
end

-- Forgets what the drives learned about the player's vehicles (a new world).
function Vehicles.reset()
    drives = {}
    Vehicles.sample, Vehicles.driveNo, Vehicles.priced = nil, 0, nil
end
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
local cached = {}
-- Read at most every ten seconds per vehicle: walking its parts is not free. One entry for each vehicle looked at in the last
-- ten seconds (two players may drive), the older ones let go as a new one is read.
function Vehicles.state(v)
    local now = Clock.wallMs()
    -- What it tows is checked every time (cheap): hitching a trailer is a new context at once.
    local trailer = v:getVehicleTowing()
    local towing = trailer and trailer:getScriptName() or nil
    local c = cached[v]
    if c and now - c.at < 10000 and c.state.trailer == towing then return c.state end
    local s = Vehicles.read(v)
    for other, entry in pairs(cached) do
        if now - entry.at >= 10000 then cached[other] = nil end
    end
    cached[v] = { at = now, state = s }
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
    for _, storage in ipairs(Cars.storage(v)) do load, read = load + storage.container:getContentsWeight(), true end
    out.load = read and load or nil
    return out
end

-- A car is told by the core's identity, its key id and its model (World/Vehicles), as every module tells one: two models that
-- share a key id are two cars. Nil for a car with no identity.
local function keyOf(v)
    local id, script = Cars.identity(v)
    return id and (tostring(id) .. ":" .. script) or nil
end
Vehicles.keyOf = keyOf

function Vehicles.describe(v)
    local key = keyOf(v)
    if not key then return nil end
    local fuel, capacity = tank(v)
    return { key = key, script = v:getScriptName(), name = title(v), x = math.floor(v:getX()), y = math.floor(v:getY()),
        fuel = fuel, capacity = capacity, at = getGameTime():getWorldAgeHours() }
end

function Vehicles.remember(v, why)
    local described = Vehicles.describe(v)
    if not described then return nil end
    described.own = true
    local record = Memory.rememberVehicle(described)
    log:event("vehicle", { what = "remembered", why = why, vehicle = Log.describe.vehicle(v), key = record.key })
    return record
end

function Vehicles.find(v)
    local key = keyOf(v)
    return key and Memory.vehicles[key] or nil
end

-- Pace from real movement; fuel from real consumption over a decent distance.
-- `who` is the player's body (or character).
function Vehicles.tick(who, now)
    local body = type(who) == "table" and who or Body.of(who)
    if not body then return end
    local player = body.character
    local d = driveOf(body.num)
    local v = player:getVehicle()
    local x, y = player:getX(), player:getY()
    local last = d.sample
    local driving = v ~= nil and v:getDriver() == player
    d.sample = { x = x, y = y, t = now, v = v, driving = driving, speed = getGameSpeed() }
    Vehicles.sample = d.sample
    if not driving then d.road, d.roadAt, d.stood = nil, nil, Vehicles.STOP end
    -- Nothing is known of the road after a break in the watching: another vehicle, another game speed, a late tick, a jump.
    if not last or last.v ~= v or last.speed ~= 1 or getGameSpeed() ~= 1 then d.run, d.road, d.roadAt = nil, nil, nil return end
    local dt = (now - last.t) / 1000
    if dt <= 0 or dt > 3 then d.run, d.road, d.roadAt = nil, nil, nil return end
    local moved = Geom.dist(x, y, last.x, last.y)
    local rate = moved / dt
    if rate > 60 then d.run, d.road, d.roadAt = nil, nil, nil return end -- teleport
    if driving then
        if rate > 0.6 then
            if (d.stood or Vehicles.STOP) >= Vehicles.STOP then
                -- A new drive does not go on from the distance of the last: a run begun in it counts only what is driven in it.
                Vehicles.driveNo = Vehicles.driveNo + 1
                d.drive = Vehicles.driveNo
                d.run = nil
            end
            d.stood = 0
        else
            d.stood = (d.stood or 0) + dt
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
            if slot == "drive" then d.road, d.roadAt = nil, now end
            if slot == "drive" and Roads.ready then
                local edge, seg, capped = Roads.under(x, y, 12, d.hint)
                if capped then
                    -- The look was cut short by the cap (Roads.UNDER_CAP), so a road found may not be the nearest and none
                    -- found may be there: the sample is not used for the road pace, neither learned as plain nor counted,
                    -- candidate or not. Said now and then.
                    skip = true
                    -- (The road found, if any, is kept only as where to start the next look. A look that is cut short never confirms
                    -- it, so where the cap is reached every time (more than Roads.UNDER_CAP segments of a stretch in the cells about
                    -- the car) no sample is used for the road pace: the road pace does not learn in so dense a place, as the
                    -- CHANGELOG says; the plain pace does.)
                    d.hint = edge and { edge = edge, seg = seg, confirmed = false } or nil
                    d.capped = (d.capped or 0) + 1
                    if d.capped == 1 or d.capped % 100 == 0 then
                        log:event("vehicle", { what = "road under the car not found within the cap", capped = d.capped, cap = Roads.UNDER_CAP, why = "the sample is not used for the road pace" })
                    end
                elseif edge then
                    -- A full look found it: confirmed, so the next look may start and end there.
                    d.hint = { edge = edge, seg = seg, confirmed = true }
                    sample = rate * Roads.REFERENCE_SPEED / Roads.speed(edge.street)
                    d.road = Travel.roadClass(Roads.speed(edge.street))
                else
                    d.hint = nil
                end
            end
            if slot == "drive" then
                -- The plain pace, learned whatever the road.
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
    if not driving then d.run = nil return end
    local fuel = tank(v)
    if not fuel then return end
    local run = d.run
    -- Only fuel burnt by driving is learned from: a refill, a change of vehicle or of what
    -- it tows, or fuel gone while standing still (a leak, a siphon) starts over.
    local state = Vehicles.state(v)
    -- What it tows is part of the context: another trailer is another context.
    local context = Travel.context(v:getScriptName(), state.towing and state.trailer or false, state.load)
    if not run or run.v ~= v or fuel > run.fuel + 0.01 or run.context ~= context then
        d.run = newRun(v, fuel, context)
        return
    end
    -- Fuel gone while standing still (taken out, a leak), added up over the run, is not
    -- driving: past a trace, start over from here.
    if moved < 0.2 then run.stillLoss = (run.stillLoss or 0) + math.max(0, (run.last or run.fuel) - fuel) end
    if (run.stillLoss or 0) > 0.01 then
        log:event("vehicle", { what = "fuel gone standing still", used = run.stillLoss, why = "not learned: a leak or siphon is not driving" })
        d.run = newRun(v, fuel, context)
        return
    end
    run.last = fuel
    run.d = run.d + moved
    -- Where it was driven: the class of the road found by a look made in this tick; movement with no look (too slow for one), no
    -- road found or a look cut short is not counted for any class, so it counts against every class's share of the run.
    if d.road and d.roadAt == now then run.byRoad[d.road] = (run.byRoad[d.road] or 0) + moved end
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
        if class then r, gone = Travel.RoadFuel.add(context, class, run.fuel - fuel, run.d, d.drive) end
        log:event("vehicle", { what = "fuel learned", context = context, tiles = Num.round(run.d), used = run.fuel - fuel, perTile = per, samples = s and s.n, mean = s and s.mean,
            road = class or "mixed or not known", roadDrives = r and r.n, drive = d.drive })
        if gone then log:event("vehicle", { what = "road fuel statistics let go", key = gone, why = "the store holds " .. Travel.ROAD_CONTEXTS .. " and this is the least recently learned" }) end
        d.run = newRun(v, fuel, context)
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
function Vehicles.assess(who, tiles)
    local body = type(who) == "table" and who or Body.of(who)
    local v = body and body.character:getVehicle()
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
    else
        input.n = s.n
    end
    return Fuel.assess(input)
end

-- The vehicle the player is in and how full its tank is, to the nearest per cent: what changes
-- when the vehicle changes or is refuelled, for the panels that say what the fuel needs.
function Vehicles.stamp(who)
    local body = type(who) == "table" and who or Body.of(who)
    local v = body and body.character:getVehicle()
    if not v then return "" end
    local fuel, capacity = tank(v)
    return (keyOf(v) or "?") .. ":" .. ((fuel and capacity and capacity > 0) and tostring(Num.round(fuel / capacity * 100)) or "?")
end

-- The distance still to go on the route, in tiles: what is left while it is followed, else all of it.
function Vehicles.tilesToGo()
    local left = Route.remaining and Route.remaining() or nil
    return left or Route.length or 0
end

return Vehicles
