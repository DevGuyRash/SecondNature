-- What the rest of a route needs in fuel against what the tank holds. Plain Lua: numbers in,
-- numbers and sentences out; `Vehicles.assess` reads the vehicle and the learned statistics.
--
-- The need is the distance still to go times the fuel per tile learned for this vehicle in
-- this context (Travel). With three drives or more that rate has a spread, and the need is a
-- range: one spread either side of the mean (the slowest the rate can fall is a quarter of the
-- mean, as Travel.range has it). Then the answer follows the range and nothing else:
--   short   the tank holds less than even the low end needs: it may not reach
--   unsure  the tank holds more than the low end and less than the high end
--   fits    the tank holds more than the high end
-- With fewer drives there is one estimate and no range, so a tank that is not empty is never
-- "may not reach": the estimate is shown as one, with how many drives it rests on, and a tank
-- below it is "unsure". An empty tank with distance to go is short on any rate above nothing.
-- No learned rate is "unlearned", never a guess; no readable tank is "noTank". While a leg of the
-- route is still being worked out the distance is a placeholder: "working", no verdict at all.
local Fuel = {}

-- The lowest the fuel per tile is taken at, as a share of the mean (Travel.range's floor).
Fuel.FLOOR = 0.25

-- input = { tiles, tank, capacity, n, mean, sd, min, from, other, towing, working, scope }
--   tiles     distance still to go, in tiles (nil or 0: nothing to say)
--   tank      what the tank holds now (nil: cannot be read), capacity what it can hold (or nil)
--   n, mean, sd   the learned rate (fuel per tile), how many drives it rests on, and its spread
--                 (sd only with `min` drives or more); mean nil or 0 is not learned
--   from      "context", "vehicle" or "legacy": where the rate was learned
--   scope     where the route ahead was priced by its roads, Travel.priceRoute's answer (mean and sd are then its own); see Fuel.scope
--   other     true when it was learned without the load the vehicle carries now
--   towing    true when the vehicle tows something now
--   working   true when a leg of the route is still being worked out
--   (n is nil for a rate kept from an older version: how many drives it came from is not known)
-- Returns { state, need = { lo, est, hi }, reach = { lo, est, hi } (tiles the tank goes at the
-- high, mean and low rate), tank, capacity, tiles, n, min, from, other, towing, mean }.
function Fuel.assess(input)
    local a = { tank = input.tank, capacity = input.capacity, tiles = input.tiles, n = input.n, min = input.min or 3,
        from = input.from, other = input.other, towing = input.towing, mean = input.mean, scope = input.scope }
    if not input.tiles or input.tiles <= 0 then a.state = "noRoute" return a end
    if input.working then a.state = "working" return a end
    if input.tank == nil then a.state = "noTank" return a end
    if not input.mean or input.mean <= 0 then a.state = "unlearned" return a end
    local est = input.tiles * input.mean
    local sd = input.sd
    a.reach = { est = input.tank / input.mean }
    if not sd then
        a.need = { est = est }
        if input.tank <= 0 then a.state = "short"
        elseif input.tank < est then a.state = "unsure"
        else a.state = "estimate" end
        return a
    end
    local lowRate, highRate = math.max(input.mean - sd, input.mean * Fuel.FLOOR), input.mean + sd
    local lo, hi = input.tiles * lowRate, input.tiles * highRate
    a.need = { lo = lo, est = est, hi = hi }
    a.reach = { lo = input.tank / highRate, est = input.tank / input.mean, hi = input.tank / lowRate }
    if input.tank < lo then a.state = "short"
    elseif input.tank < hi then a.state = "unsure"
    else a.state = "fits" end
    return a
end

-- The game's units, one decimal.
local function units(v) return tostring(math.floor(v * 10 + 0.5) / 10) end

-- Fuel as the player reads it: a share of a full tank where that is known, else the game's units.
local function amount(a, v, say)
    if a.capacity and a.capacity > 0 then return tostring(math.floor(v / a.capacity * 100 + 0.5)) .. "%" end
    return say("fuelUnits", units(v))
end
Fuel.amount = amount

-- Which drives the rate of an estimate rests on, where the route ahead was priced by its roads (Travel.priceRoute: `a.scope` =
-- { used, fell, baseShare, need }): { line, why }. The classes of road that have enough separate drives are priced at their own
-- rate; the rest of the route, the classes that have not and what is on no road found (straight legs, the gaps), at the rate of any
-- road. The line says which classes are which and, when part of the route is at the any-road rate, how much; the sentence says the
-- share and the number of drives asked. Nil where there was no mix to price by, or nothing of the route lies on a class (nothing is
-- claimed of a scope that was not tried: the rate is the context's on any road), and for a rate kept from before the statistics
-- were told apart by road.
function Fuel.scope(a, say)
    local sc = a.scope
    if not sc or a.from == "legacy" or (#sc.used == 0 and #sc.fell == 0) then return nil end
    local function names(list)
        local out = {}
        for i, e in ipairs(list) do out[i] = say("roadClass_" .. e.class) end
        return table.concat(out, ", ")
    end
    local pct = math.floor((sc.baseShare or 0) * 100 + 0.5)
    local share = tostring(pct) .. "%"
    -- Where the share at the any-road rate rounds to all of it, the classes with enough drives hold next to nothing: the row does not
    -- claim road pricing for them.
    if pct >= 100 then
        if #sc.fell > 0 then
            return { line = say("fuelScopeFew", names(sc.fell)), why = say("fuelWhyScopeFew", names(sc.fell), share, tostring(sc.need)) }
        end
        return { line = say("fuelScopeAnyRoad"), why = say("fuelWhyScopeAnyRoad", tostring(sc.need)) }
    end
    if #sc.fell == 0 then
        if pct <= 0 then
            return { line = say("fuelScopeRoad", names(sc.used)), why = say("fuelWhyScopeRoad", names(sc.used), tostring(sc.need)) }
        end
        return { line = say("fuelScopeRest", names(sc.used), share), why = say("fuelWhyScopeRest", names(sc.used), tostring(sc.need), share) }
    elseif #sc.used == 0 then
        return { line = say("fuelScopeFew", names(sc.fell)), why = say("fuelWhyScopeFew", names(sc.fell), share, tostring(sc.need)) }
    end
    return { line = say("fuelScopeMixed", names(sc.used), names(sc.fell), share), why = say("fuelWhyScopeMixed", names(sc.used), names(sc.fell), share, tostring(sc.need)) }
end

-- What to say. `say(key, ...)` is the translation, `distance(tiles)` how a distance is written.
-- Returns { title, lines, tone, why }: the verdict first, as a short title ("Fuel: may not reach");
-- the lines under it (what is needed, the tank, what the figure rests on), each broken to the
-- width of the row that shows them; "bad" when it may not reach, "maybe" when unsure (nil
-- otherwise); and the sentences of the whole explanation. Nothing (title nil) when no route is left.
function Fuel.lines(a, say, distance)
    local out = { why = {}, lines = {} }
    if a.state == "noRoute" then return out end
    local why, lines = out.why, out.lines
    why[#why + 1] = say("fuelWhyRoute", distance(a.tiles))
    if a.state == "noTank" then
        out.title = say("fuelTitleNoTank")
        lines[1] = say("fuelNoTank")
        why[#why + 1] = say("fuelWhyNoTank")
        return out
    end
    if a.state == "working" then
        out.title = say("fuelTitleWorking")
        lines[1] = say("fuelWorking")
        why[#why + 1] = say("fuelWhyWorking")
        return out
    end
    local have = amount(a, a.tank, say)
    if a.state == "unlearned" then
        out.title = say("fuelTitleUnlearned")
        if a.towing then lines[1] = say("fuelUnlearnedTow", tostring(a.n or 0), tostring(a.min))
        else lines[1] = say("fuelUnlearned", tostring(a.n or 0), tostring(a.min)) end
        lines[2] = say("fuelRowTank", have)
        if a.towing then why[#why + 1] = say("fuelWhyUnlearnedTow", tostring(a.n or 0), tostring(a.min))
        else why[#why + 1] = say("fuelWhyUnlearned", tostring(a.n or 0), tostring(a.min)) end
        why[#why + 1] = say("fuelWhyLearn", tostring(a.min))
        return out
    end
    local n = a.need
    local needText = n.lo and say("fuelNeedRange", amount(a, n.est, say), amount(a, n.lo, say), amount(a, n.hi, say)) or say("fuelNeedAbout", amount(a, n.est, say))
    if a.state == "short" then out.title = say("fuelTitleShort")
    elseif a.state == "unsure" then out.title = say("fuelTitleUnsure")
    elseif a.state == "fits" then out.title = say("fuelTitleFits")
    else out.title = say("fuelTitleEstimate") end
    lines[1] = say("fuelRow", needText, have)
    -- With no range (too few drives) the one estimate says how many drives it rests on.
    -- (A rate from an older version has no count of drives to say: the line about it says what it is.)
    if not n.lo and a.from ~= "legacy" then lines[#lines + 1] = say("fuelNoRange", tostring(a.n or 0), tostring(a.min)) end
    if a.other then lines[#lines + 1] = say("fuelOtherLoad") end
    if a.from == "legacy" then lines[#lines + 1] = say("fuelLegacy") end
    -- Which drives the figure rests on: this class of road, or any road (and why not the class: too few drives, or the road
    -- under the car is not known).
    local scope = Fuel.scope(a, say)
    if scope then lines[#lines + 1] = scope.line end
    if a.state == "short" then out.tone = "bad" elseif a.state == "unsure" then out.tone = "maybe" end
    -- The explanation, one sentence for each thing it rests on.
    why[#why + 1] = say("fuelWhyNeed", needText)
    why[#why + 1] = say("fuelWhyTank", have, units(a.tank), a.capacity and a.capacity > 0 and units(a.capacity) or "?")
    if a.state == "short" and not n.lo then why[#why + 1] = say("fuelWhyEmpty")
    elseif a.state == "short" then why[#why + 1] = say("fuelWhyShort", amount(a, n.lo, say))
    elseif a.state == "unsure" and n.lo then why[#why + 1] = say("fuelWhyUnsure", amount(a, n.lo, say), amount(a, n.hi, say))
    elseif a.state == "fits" then why[#why + 1] = say("fuelWhyFits", amount(a, n.hi, say))
    elseif a.from ~= "legacy" then why[#why + 1] = say("fuelWhyOneEstimate", tostring(a.n or 0), tostring(a.min)) end
    if a.other then why[#why + 1] = say("fuelWhyOther") end
    if a.from == "legacy" then why[#why + 1] = say("fuelWhyLegacy") end
    if scope then why[#why + 1] = scope.why end
    why[#why + 1] = say("fuelWhyRange")
    return out
end

-- The short warning for the maneuver strip: only when it may not reach or is unsure, else nil.
function Fuel.hud(a, say)
    if a.state == "short" then return say("fuelHudShort", amount(a, a.need.lo or a.need.est, say), amount(a, a.tank, say)) end
    if a.state == "unsure" then return say("fuelHudUnsure", amount(a, a.tank, say)) end
    return nil
end

return Fuel
