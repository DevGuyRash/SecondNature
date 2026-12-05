-- A small world for the Safety suites: the globals, cell, survivor and zombies that Sense.snapshot reads, shaped like
-- the game's (IsoPlayer, IsoZombie, IsoGridSquare, Stats), every method a Lua function taking self. A method the
-- double does not have fails loudly, as a call to a missing method does in the game (so a test that makes the code read
-- something new must say what the game answers). Every call is counted (D.calls) and may move a clock (D.onCall).
local D = { calls = 0 }

local function strict(object, label)
    for key, value in pairs(object) do
        if type(value) == "function" then
            object[key] = function(...)
                D.calls = D.calls + 1
                if D.onCall then D.onCall() end
                return value(...)
            end
        end
    end
    return setmetatable(object, { __index = function(_, key)
        error("the " .. label .. " double has no method " .. tostring(key), 2)
    end })
end

-- A Java Integer in Kahlua: userdata that tonumber() rejects but tostring() prints.
function D.int(n) return setmetatable({}, { __tostring = function() return tostring(n) end }) end

-- A java.util list or Stack: size() and get(i), zero based.
function D.list(items)
    return strict({ size = function() return #items end, get = function(_, i) return items[i + 1] end }, "list")
end

-- A square of an open field: nothing to hop, nothing blocking, lit, in view; opts room, building, canSee.
function D.square(opts)
    opts = opts or {}
    return strict({
        getRoom = function() return opts.room or nil end,
        getBuilding = function() return opts.building or nil end,
        getHoppableTo = function() return nil end,
        isBlockedTo = function() return false end,
        isCanSee = function() return opts.canSee ~= false end,
        getLightLevel = function() return 1 end,
    }, "square")
end

-- The game's three live zombie counts for the survivor of world `w`, by the rules of the installed game's Lua-visible
-- engine (read with javap): IsoZombie.postUpdateInternal adds one to the targeted player's chasing count for every
-- loaded zombie whose target is a player, at any distance in any state; IsoPlayer.updateLOS counts a zombie that is
-- visible to the player and under 3 tiles as very close, fake-dead ones too, and one under 7 tiles in the survivor's
-- room, not fake-dead, on the survivor's floor or the one below, as visible.
function D.engineStats(w)
    local chasing, close, visible = 0, 0, 0
    for _, z in ipairs(w.zombies) do
        local o = z.opts
        if not o.dead then
            if o.target == w.player then chasing = chasing + 1 end
            local d = math.sqrt(o.x * o.x + o.y * o.y)
            if o.inView ~= false then
                if d < 3 then close = close + 1 end
                local sameRoom = (o.square and o.square.room or nil) == nil
                if d < 7 and not o.fakeDead and sameRoom and (o.z or 0) >= w.z - 1 then visible = visible + 1 end
            end
        end
    end
    return D.stats(chasing, close, visible)
end

-- A stats object with fixed counts (Java Integers) and the survivor's stats.
function D.stats(chasing, close, visible)
    return strict({
        getNumChasingZombies = function() return D.int(chasing or 0) end,
        getNumVeryCloseZombies = function() return D.int(close or 0) end,
        getNumVisibleZombies = function() return D.int(visible or 0) end,
        get = function() return 1 end,
    }, "stats")
end

-- A zombie: opts x, y, z, state, walk ("slow1" is a shambler by the game's walk types), target, down, dead, fakeDead,
-- square (opts for D.square), inView.
function D.zombie(opts)
    local z = strict({
        getX = function() return opts.x end, getY = function() return opts.y end, getZ = function() return opts.z or 0 end,
        isDead = function() return opts.dead == true end,
        isFakeDead = function() return opts.fakeDead == true end,
        isCrawling = function() return opts.crawling == true end,
        isProne = function() return false end,
        isKnockedDown = function() return opts.down == true end,
        isOnFloor = function() return opts.down == true end,
        getWalkType = function() return opts.walk or "slow1" end,
        getCurrentStateName = function() return opts.state or "WalkTowardState" end,
        getCurrentState = function() return nil end,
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
        getCurrentSquare = function() return D.square(opts.square) end,
        getPathFindBehavior2 = function() return strict({ isMovingUsingPathFind = function() return false end }, "path") end,
        isMoving = function() return opts.target ~= nil end,
        getForwardDirectionX = function() return 1 end, getForwardDirectionY = function() return 0 end,
        getBodyPartClothingDefense = function() return 0 end,
        getAttackOutcome = function() return nil end,
        getVariableString = function() return "" end, getVariableBoolean = function() return false end,
    }, "zombie")
    z.opts = opts
    return z
end

-- The world: installs the globals the snapshot reads and returns { player, zombies, spotted, cell, ... }. The survivor
-- stands at 0, 0 on the ground floor in the open (w.z moves it a floor).
function D.world(opts)
    opts = opts or {}
    local w = { zombies = opts.zombies or {}, spotted = opts.spotted or {}, z = 0 }
    local player
    player = strict({
        getX = function() return 0 end, getY = function() return 0 end, getZ = function() return w.z end,
        getPlayerNum = function() return D.int(0) end,
        isLocalPlayer = function() return true end,
        isDead = function() return w.dead == true end,
        isOnFire = function() return w.onFire == true end,
        getCurrentSquare = function() return D.square() end,
        getCurrentBuilding = function() return nil end,
        getVehicle = function() return nil end,
        getStats = function() return w.stats or D.engineStats(w) end,
        getSpottedList = function()
            if w.spottedFails then error("getSpottedList is not there") end
            return D.list(w.spotted)
        end,
        getInventoryWeight = function() return 1 end, getMaxWeight = function() return 8 end,
        getPerkLevel = function() return 0 end,
        getMoodles = function() return strict({ getMoodleLevel = function() return 0 end }, "moodles") end,
        getLookAngleRadians = function() return 0 end,
        getForwardDirectionX = function() return 1 end, getForwardDirectionY = function() return 0 end,
        getPacingMod = function() return 1 end, getRecoveryMod = function() return 1 end,
        getHyperthermiaMod = function() return 1 end,
        getLightfootMod = function() return 1 end, getNimbleMod = function() return 1 end,
        getSneakSpotMod = function() return 1 end,
        hasTrait = function() return false end,
        getWornItem = function() return nil end,
        getBodyDamage = function()
            return strict({ getOverallBodyHealth = function() return 100 end,
                getNumPartsScratched = function() return 0 end, getNumPartsBitten = function() return 0 end,
                getNumPartsBleeding = function() return D.int(opts.bleeding or 0) end }, "body damage")
        end,
        isAllowRun = function() return true end, isSneaking = function() return false end,
        isKnockedDown = function() return false end, getCurrentStateName = function() return "IdleState" end,
        isClimbing = function() return false end, isSitting = function() return false end,
        isResting = function() return false end, isDraggingCorpse = function() return false end,
        isUnlimitedEndurance = function() return false end, isAllowSprint = function() return true end,
        canSprint = function() return true end,
        getCurrentState = function() return nil end,
    }, "player")
    w.player = player
    w.cell = strict({
        getZombieList = function() return D.list(w.zombies) end,
        getGridSquare = function() return D.square() end,
    }, "cell")
    getCell = function() return w.cell end
    isClient = function() return false end
    getServerFPS = function() return 60 end
    getAverageFPS = function() return 60 end
    getCore = function()
        return strict({ isOptionAutoProneAtk = function() return true end,
            getIgnoreProneZombieRange = function() return 1.5 end }, "core")
    end
    getGameTime = function()
        return strict({ getRealworldSecondsSinceLastUpdate = function() return 1 / 60 end,
            getMultiplier = function() return 1 end }, "game time")
    end
    getSandboxOptions = function()
        return strict({ getEnduranceRegenMultiplier = function() return 1 end }, "sandbox options")
    end
    getClimateManager = function()
        return strict({ getRainIntensity = function() return 0 end, getFogIntensity = function() return 0 end }, "climate")
    end
    getWorldSoundManager = function() return strict({ getHearingMultiplier = function() return 1 end }, "sounds") end
    SandboxVars = { ZombieLore = {} }
    ZomboidGlobals = { RunningEnduranceReduce = 0.0, SprintingEnduranceReduce = 0.0, ImobileEnduranceIncrease = 0.0 }
    Perks = { Strength = "Strength", Fitness = "Fitness" }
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
