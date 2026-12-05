-- A small world for the Safety suites: the globals, cell, survivor and zombies that Sense.snapshot reads, shaped like
-- the game's (IsoPlayer, IsoZombie, IsoGridSquare, Stats), every method a Lua function taking self. The values a test
-- cares about are set; any other call the snapshot makes answers false, which the game's boolean getters give for "no"
-- and which Sense reads as not available for the numbers it guards with pcall and type checks.
local D = {}

local function quiet(object)
    return setmetatable(object, { __index = function() return function() return false end end })
end

-- A Java Integer in Kahlua: userdata that tonumber() rejects but tostring() prints.
function D.int(n) return setmetatable({}, { __tostring = function() return tostring(n) end }) end

function D.list(items)
    return { size = function() return #items end, get = function(_, i) return items[i + 1] end }
end

-- A square of an open field: nothing to hop, nothing blocking, no building or room, lit, in view.
function D.square(opts)
    opts = opts or {}
    return quiet({
        getRoom = function() return opts.room or nil end,
        getBuilding = function() return opts.building or nil end,
        getHoppableTo = function() return nil end,
        isBlockedTo = function() return false end,
        isCanSee = function() return opts.canSee ~= false end,
        getLightLevel = function() return 1 end,
        getX = function() return opts.x or 0 end,
        getY = function() return opts.y or 0 end,
        HasStairs = function() return false end,
    })
end

-- A stats object for the game's own zombie counts.
function D.stats(chasing, close, visible)
    return quiet({
        getNumChasingZombies = function() return D.int(chasing or 0) end,
        getNumVeryCloseZombies = function() return D.int(close or 0) end,
        getNumVisibleZombies = function() return D.int(visible or 0) end,
        get = function() return 1 end,
    })
end

-- A zombie: opts x, y, state, walk ("slow1" is a shambler by the game's walk types), target, down, spotted by the
-- survivor is the world's business.
function D.zombie(opts)
    local z
    z = quiet({
        getX = function() return opts.x end, getY = function() return opts.y end, getZ = function() return opts.z or 0 end,
        isDead = function() return opts.dead == true end,
        isFakeDead = function() return opts.fakeDead == true end,
        isCrawling = function() return opts.crawling == true end,
        isKnockedDown = function() return opts.down == true end,
        isOnFloor = function() return opts.down == true end,
        getWalkType = function() return opts.walk or "slow1" end,
        getCurrentStateName = function() return opts.state or "WalkTowardState" end,
        getHealth = function() return 1 end,
        getHitTime = function() return 0 end,
        getTargetSeenTime = function() return opts.targetSeen or 0 end,
        getLookAngleRadians = function() return 0 end,
        getFireKillRate = function() return 0.1 end,
        getTarget = function() return opts.target end,
        isTargetVisible = function() return opts.target ~= nil end,
        isTargetLocationKnown = function() return opts.target ~= nil end,
        isRemoteZombie = function() return false end,
        isLocal = function() return true end,
        getCurrentSquare = function() return opts.square or D.square() end,
        getPathFindBehavior2 = function() return quiet({}) end,
        isMoving = function() return opts.target ~= nil end,
        getForwardDirectionX = function() return 1 end, getForwardDirectionY = function() return 0 end,
        getBodyPartClothingDefense = function() return 0 end,
    })
    return z
end

-- The world: installs the globals the snapshot reads and returns { player, zombies = {...}, spotted = {...} }. The
-- survivor stands at 0, 0 on the ground floor in the open.
function D.world(opts)
    opts = opts or {}
    local w = { zombies = opts.zombies or {}, spotted = opts.spotted or {} }
    local player
    player = quiet({
        getX = function() return 0 end, getY = function() return 0 end, getZ = function() return 0 end,
        getPlayerNum = function() return D.int(0) end,
        isLocalPlayer = function() return true end,
        isDead = function() return w.dead == true end,
        getCurrentSquare = function() return D.square() end,
        getCurrentBuilding = function() return nil end,
        getVehicle = function() return nil end,
        getStats = function() return w.stats or D.stats() end,
        getSpottedList = function() return D.list(w.spotted) end,
        getInventoryWeight = function() return 1 end, getMaxWeight = function() return 8 end,
        getPerkLevel = function() return 0 end,
        getMoodles = function() return quiet({ getMoodleLevel = function() return 0 end }) end,
        getLookAngleRadians = function() return 0 end,
        getForwardDirectionX = function() return 1 end, getForwardDirectionY = function() return 0 end,
        getPacingMod = function() return 1 end, getRecoveryMod = function() return 1 end,
        getHyperthermiaMod = function() return 1 end,
        getLightfootMod = function() return 1 end, getNimbleMod = function() return 1 end,
        getSneakSpotMod = function() return 1 end,
        getWornItem = function() return nil end,
        getBodyDamage = function() return quiet({ getOverallBodyHealth = function() return 100 end,
            getNumPartsScratched = function() return 0 end, getNumPartsBitten = function() return 0 end,
            getNumPartsBleeding = function() return opts.bleeding or 0 end }) end,
        isAllowRun = function() return true end,
    })
    w.player = player
    w.cell = quiet({
        getZombieList = function() return D.list(w.zombies) end,
        getGridSquare = function() return D.square() end,
    })
    getCell = function() return w.cell end
    isClient = function() return false end
    getServerFPS = function() return 60 end
    getAverageFPS = function() return 60 end
    getCore = function() return quiet({ isOptionAutoProneAtk = function() return true end,
        getIgnoreProneZombieRange = function() return 1.5 end }) end
    getGameTime = function()
        return quiet({ getRealworldSecondsSinceLastUpdate = function() return 1 / 60 end, getMultiplier = function() return 1 end })
    end
    getSandboxOptions = function() return quiet({ getEnduranceRegenMultiplier = function() return 1 end }) end
    getClimateManager = function()
        return quiet({ getRainIntensity = function() return 0 end, getFogIntensity = function() return 0 end })
    end
    getWorldSoundManager = function() return { getHearingMultiplier = function() return 1 end } end
    SandboxVars = { ZombieLore = {} }
    ZomboidGlobals = { RunningEnduranceReduce = 0.0, SprintingEnduranceReduce = 0.0, ImobileEnduranceIncrease = 0.0 }
    Perks = { Strength = "Strength" }
    MoodleType = { HEAVY_LOAD = "HEAVY_LOAD", PANIC = "PANIC" }
    CharacterStat = { ENDURANCE = "ENDURANCE", FATIGUE = "FATIGUE" }
    CharacterTrait = { OVERWEIGHT = "o", ATHLETIC = "a", ASTHMATIC = "as", GRACEFUL = "g", CLUMSY = "c" }
    ItemBodyLocation = { SHOES = "SHOES" }
    -- The game's own classifier of a walk type (IsoZombie.getSpeedTypeFromWalkType): sprinters 1, shamblers 3, the rest 2.
    IsoZombie = { getSpeedTypeFromWalkType = function(walk)
        if walk:find("^sprint") then return 1 end
        if walk:find("^slow") then return 3 end
        return 2
    end }
    instanceof = function(object, kind) return kind == "IsoZombie" and object ~= player and object ~= nil end
    return w
end

return D
