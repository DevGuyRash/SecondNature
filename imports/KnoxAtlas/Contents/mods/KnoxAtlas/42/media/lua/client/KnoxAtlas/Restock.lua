-- When a container can refill, following zombie.LootRespawn:
--   * a check happens each time the world's age passes a multiple of the interval,
--     or when a chunk that missed one next loads. The check is used up whether or
--     not it succeeds, so failing it means waiting for the next multiple;
--   * only in TownZone, TownZones and TrailerPark zones, without construction when
--     that is forbidden, only if nobody has been in the zone for
--     SeenHoursPreventLootRespawn hours, and not in a claimed safehouse when the
--     server says so;
--   * only containers that were opened and looted, holding fewer items than
--     MaxItemsForLootRespawn, and not player-built, corpses or composters.
-- A multiplayer client is not told whether a container counts as looted, so that is
-- nil there. A refill is also rolled like any other loot and can come up empty.
local Restock = {}

local ZONES = { TownZone = true, TownZones = true, TrailerPark = true }
Restock.zones = ZONES

-- rules = { interval, maxItems, seenHours, construction }; nil means not known
-- c = { at = world age last seen, items = count left, looted = bool or nil, playerMade }
-- place = { zone = type or nil, built, safehouse }
function Restock.status(rules, c, place, now)
    -- Off is off, whatever else cannot be read.
    if rules and rules.interval ~= nil and rules.interval <= 0 then return { state = "off" } end
    if not rules or rules.interval == nil or rules.maxItems == nil then return { state = "unknown" } end
    if c.playerMade then return { state = "never", why = "playerMade" } end
    if not (place and place.zone and ZONES[place.zone]) then return { state = "never", why = "zone" } end
    if rules.construction and place.built then return { state = "never", why = "construction" } end
    if rules.safehouse and place.safehouse then return { state = "never", why = "safehouse" } end
    if c.looted == false then return { state = "blocked", why = "untouched" } end
    if c.items >= rules.maxItems then return { state = "blocked", why = "full", limit = rules.maxItems } end
    local lastTick = math.floor(c.at / rules.interval)
    local nowTick = math.floor(now / rules.interval)
    local nextAt = (nowTick + 1) * rules.interval
    if nowTick <= lastTick then return { state = "waiting", why = "tick", hours = nextAt - now } end
    -- Whether the zone was empty long enough when the check actually ran cannot be
    -- known afterwards: an unloaded chunk runs it on arrival, a loaded one at the tick.
    if rules.seenHours > 0 then return { state = "possible", unsure = true } end
    return { state = "possible" }
end

-- A server option, so it only exists on one.
function Restock.safehouseRule()
    if not isClient() then return false end
    local o = getServerOptions():getOptionByName("SafehousePreventsLootRespawn")
    return o ~= nil and o:getValue() == true
end

local function inSafehouse(x, y)
    if not isClient() then return false end
    local list = SafeHouse.getSafehouseList()
    for i = 0, list:size() - 1 do
        local s = list:get(i)
        if x >= s:getX() and x < s:getX2() and y >= s:getY() and y < s:getY2() then return true end
    end
    return false
end

function Restock.rules()
    local options = getSandboxOptions()
    local function value(name)
        local o = options:getOptionByName(name)
        return o and o:getValue()
    end
    -- A rule this game does not have stays nil: unknown, not zero.
    return { interval = value("HoursForLootRespawn"), maxItems = value("MaxItemsForLootRespawn"),
        seenHours = value("SeenHoursPreventLootRespawn") or 0, construction = value("ConstructionPreventsLootRespawn") == true, safehouse = Restock.safehouseRule() }
end

function Restock.place(x, y)
    local zone = getWorld():getMetaGrid():getZoneAt(math.floor(x), math.floor(y), 0)
    if not zone then return nil end
    return { zone = zone:getType(), built = zone:haveCons(), safehouse = inSafehouse(math.floor(x), math.floor(y)) }
end

return Restock
