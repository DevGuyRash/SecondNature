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

-- The mechanics this file relies on, as read from zombie.LootRespawn of the build named here (javap
-- -c on its projectzomboid.jar), each with the method it was read from. This is what "validated on
-- the supported build" means: the table is checked against the running build (Restock.verify), and
-- on any other build the rules are said to be unverified rather than assumed to be the same.
-- tools/check.py --game compares the facts that can be seen in the jar with the jar itself.
Restock.MECHANICS = {
    build = "42.22.2",
    revision = "3d39148846",
    source = "zombie.LootRespawn",
    facts = {
        { id = "side", rule = "runs on the server and in single player; a client never does", where = "update, chunkLoaded: return at once when GameClient.client" },
        { id = "off", rule = "an interval of 0 or less turns it off", where = "update, checkChunk: getRespawnInterval() <= 0 returns" },
        { id = "schedule", rule = "no check before the world is one interval old; then a chunk is checked once each time floor(age / interval) rises, when the chunk is loaded, or when it next loads if it missed it; a check is used up whether or not it respawns anything",
            where = "checkChunk: age < interval returns; hour = 7 + int(age / interval) * interval; chunk.lootRespawnHour >= hour returns" },
        { id = "zone", rule = "only squares whose zone (looked up at ground level) is TownZone, TownZones or TrailerPark; the containers of every level over those squares are reached, basements included",
            where = "respawnInChunk: getGridSquare(x, y, 0).getZone(), then minLevel to maxLevel" },
        { id = "construction", rule = "skipped where ConstructionPreventsLootRespawn is on and the zone has construction", where = "respawnInChunk: Zone.haveConstruction" },
        { id = "seen", rule = "when SeenHoursPreventLootRespawn is above 0, skipped while the zone was last seen at most that many hours ago", where = "respawnInChunk: Zone.getHoursSinceLastSeen() <= seen" },
        { id = "safehouse", rule = "skipped inside a safehouse when the server's SafehousePreventsLootRespawn is on (a server option)", where = "respawnInChunk: SafeHouse.getSafeHouse(square)" },
        { id = "container", rule = "only containers that were explored and looted, never those on dead bodies, player-built objects or composters",
            where = "respawnInChunk: explored && isHasBeenLooted(); not IsoDeadBody, IsoThumpable, IsoCompost" },
        { id = "comparator", rule = "strictly fewer items than MaxItemsForLootRespawn, counting the container's own items and not what is inside bags", where = "respawnInContainer: getItems().size() >= max returns" },
        { id = "yield", rule = "the refill is rolled like any loot (ItemPickerJava.fillContainer); if the count did not change nothing happened and the container stays looted, otherwise it is no longer looted",
            where = "respawnInContainer: size unchanged returns; else setHasBeenLooted(false)" },
    },
    -- What the rules above are read from: sandbox options, with the type they must have. A server
    -- option is read on a multiplayer client only.
    options = { { name = "HoursForLootRespawn", type = "number" }, { name = "MaxItemsForLootRespawn", type = "number" },
        { name = "SeenHoursPreventLootRespawn", type = "number" }, { name = "ConstructionPreventsLootRespawn", type = "boolean" } },
    serverOptions = { { name = "SafehousePreventsLootRespawn", type = "boolean" } },
}

-- The result of the last check, or nil when none was made (as in tests).
Restock.verdict = nil

-- Checks the running game against the table. env = { build = the game's version string,
-- client = whether this is a multiplayer client, option(name), serverOption(name) }, each option
-- giving its value or nil. Returns { state = "verified" | "unverified", why = { ... } }.
function Restock.verify(env)
    local m, why = Restock.MECHANICS, {}
    local build = tostring(env.build)
    -- The version number first (and not a longer one that merely starts with it), then the
    -- revision it was built from: another revision of the same number is another build as far as
    -- these facts go.
    if string.sub(build, 1, #m.build) ~= m.build or string.find(string.sub(build, #m.build + 1, #m.build + 1), "[%d%.]") then
        why[#why + 1] = "build " .. build
    elseif not string.find(build, m.revision, 1, true) then
        why[#why + 1] = "revision of " .. m.build
    end
    for _, o in ipairs(m.options) do
        if type(env.option(o.name)) ~= o.type then why[#why + 1] = "option " .. o.name end
    end
    if env.client then
        for _, o in ipairs(m.serverOptions) do
            if type(env.serverOption(o.name)) ~= o.type then why[#why + 1] = "server option " .. o.name end
        end
    end
    return { state = #why == 0 and "verified" or "unverified", why = why, build = build }
end

local ZONES = { TownZone = true, TownZones = true, TrailerPark = true }
Restock.zones = ZONES

-- rules = { interval, maxItems, seenHours, construction, safehouse, unverified }; nil means not known
-- c = { at = world age last seen, items = count left, looted = bool or nil, playerMade }
-- place = { zone = type or nil, built, safehouse }
function Restock.status(rules, c, place, now)
    -- Rules checked against another build, or against options this one lacks, are not rules.
    if rules and rules.unverified then return { state = "unverified" } end
    -- Off is off, whatever else cannot be read.
    if rules and rules.interval ~= nil and rules.interval <= 0 then return { state = "off" } end
    if not rules or rules.interval == nil or rules.maxItems == nil then return { state = "unknown" } end
    if c.playerMade then return { state = "never", why = "playerMade" } end
    -- Where it is could not be asked: not known, not "never".
    if not place then return { state = "unknown", why = "place" } end
    if not (place.zone and ZONES[place.zone]) then return { state = "never", why = "zone" } end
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
-- Single player has no server rule (false); a client that cannot read the option does not know (nil).
function Restock.safehouseRule()
    if not isClient() then return false end
    local o = getServerOptions():getOptionByName("SafehousePreventsLootRespawn")
    if o == nil then return nil end
    return o:getValue() == true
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
        seenHours = value("SeenHoursPreventLootRespawn") or 0, construction = value("ConstructionPreventsLootRespawn"), safehouse = Restock.safehouseRule(),
        unverified = (Restock.verdict ~= nil and Restock.verdict.state ~= "verified") or nil }
end

-- Checks this game against the table, once, when the mod starts.
function Restock.check()
    local function option(name)
        local o = getSandboxOptions():getOptionByName(name)
        return o and o:getValue()
    end
    local function serverOption(name)
        local o = getServerOptions():getOptionByName(name)
        return o and o:getValue()
    end
    Restock.verdict = Restock.verify({ build = getCore():getVersion(), client = isClient(), option = option, serverOption = serverOption })
    return Restock.verdict
end

-- Where a container is, as the restock rule asks: { zone = type, ... }; { zone = nil } when
-- the game says no zone is there (LootRespawn skips such squares: javap -c, getZone() null
-- jumps past the respawn); nil when it could not be asked (no world yet, or an error).
function Restock.place(x, y)
    local ok, zone = pcall(function()
        local world = getWorld()
        local grid = world and world:getMetaGrid()
        if not grid then error("no meta grid") end
        return grid:getZoneAt(math.floor(x), math.floor(y), 0)
    end)
    if not ok then return nil end
    if not zone then return { zone = nil } end
    return { zone = zone:getType(), built = zone:haveCons(), safehouse = inSafehouse(math.floor(x), math.floor(y)) }
end

return Restock
