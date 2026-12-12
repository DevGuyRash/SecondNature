local Body = require "SecondNature/Core/Body/Body"
local Presence = require "SecondNature/Core/Body/Presence"
local Stations = require "SecondNature/Autopilot/Stations"
local Progress = require "SecondNature/Autopilot/Progress"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Find = require "SecondNature/Core/Items/Find"
local Wants = require "SecondNature/Core/Items/Wants"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Options = require "SecondNature/Autopilot/Options"

local Workbench = {}

function Workbench.available()
    return Progress.inventions() and InventionsMenu.workbench.doBuildMenu ~= nil and LSInv ~= nil and LSUtil ~= nil and HiddenSkills ~= nil or false
end

function Workbench.admit(player)
    if Workbench.available() and Progress.inventing(player) then return true end
    return false, "Lifestyle's invention workbench is unavailable."
end

function Workbench.ready(ctx)
    -- Lifestyle keeps a single active context, including in split screen.
    for body in Body.locals() do
        if Presence.menuOpen(body) then return false, "Waiting for the open menu." end
    end
    return Workbench.admit(ctx.player)
end

-- Ask the provider which object names currently offer its workbench, including
-- the occupied forms. Keep the same origin and access gates as other stations.
local function station(ctx)
    local player = ctx.player
    local kinds = {}
    for _, entry in ipairs(Progress.inventions() or {}) do
        if entry.contextname == InventionsMenu.workbench then
            kinds[entry.customname] = kinds[entry.customname] or {}
            kinds[entry.customname][entry.groupname] = true
        end
    end
    local function identify(object)
        local props = Safe.call(Safe.call(object, "getSprite"), "getProperties")
        local names = props and kinds[Safe.call(props, "get", "CustomName")]
        if names and names[Safe.call(props, "get", "GroupName")] then return {object = object} end
    end
    local own = player:getModData().invData
    local id = own and own.lsWkID
    local best, distance
    for _, bench in ipairs(Stations.near(player, ctx.state, "inventing", identify)) do
        local object = bench.object
        local data = object:getModData()
        local occupied = LSInv.getWorkbenchEmptySprite(LSUtil.getObjSpriteName(object))
        if object:getSquare() == bench.square and not Stations.taken(player, bench)
                and Find.permitted(player, bench.square, "interact")
                and (id and occupied and id == data.lsWkID or not id and not occupied) then
            local away = Stations.distance(player, bench)
            if not distance or away < distance then
                -- Use the provider's own front-square check without starting its walk.
                local ok, walk = Hooks.swap(ISTimedActionQueue, "add", function() end, LSUtil.walkToFront, player, object)
                if ok and walk then best, distance = object, away end
            end
        end
    end
    return best
end

Wants.family("workbench", function(kind)
    return {label = kind, bulk = true, stock = true, match = function(_, item)
        return item:getFullType() == kind or item:getType() == kind
    end}
end)

Wants.family("benchTool", function(tag)
    return {label = tag, match = function(_, item)
        local key = ItemTag and ItemTag[tag]
        return key and item:hasTag(key) and not item:isBroken() and (not item:IsDrainable() or item:getCurrentUses() > 0)
    end}
end)

-- Capture the tool requests of this actual phase, not a second list of
-- requirements. Stock reads carried tools; the runner can also look beyond them.
local function inspect(player, object)
    local menu = require "SecondNature/Autopilot/WorkbenchMenu"
    local missing
    local function watch(fn)
        return function(who, tag, ...)
            local value = fn(who, tag, ...)
            if not value and not missing and who == player and tag then missing = string.upper(tag) end
            return value
        end
    end
    local ok, inner, options, reason = Hooks.swap(LSUtil, "getItem", watch(LSUtil.getItem), Hooks.swap,
        LSUtil, "hasItem", watch(LSUtil.hasItem), menu.read, player, object)
    if not ok or not inner then return nil, "Lifestyle could not inspect the workbench." end
    return options, reason, missing
end

local function materials(ctx, cost)
    if type(cost) ~= "table" then return end
    local player = ctx.player
    for kind, count in pairs(cost) do
        if type(kind) == "string" and Num.of(count, 0) > 0 then
            local have = require("SecondNature/Autopilot/WorkbenchMenu").held(player, kind)
            if have < count then return "workbench:" .. kind, "Looking for " .. kind, count - have end
        end
    end
end

local order = {"invent", "research", "production"}
local function pick(ctx, options)
    if options.get then return "get" end
    if options.work then return "work" end
    for offset = 0, #order - 1 do
        local i = ((ctx.plan.workbenchTurn or 1) + offset - 1) % #order + 1
        local action = order[i]
        if options[action] then return action, i end
        -- Give Production a supply search on its turn before falling back to another action.
        if action == "production" and not ctx.lastRequested and Options.searchNearby() and options.alternatives and #options.alternatives > 0 then return end
    end
end

function Workbench.choose(ctx)
    local player = ctx.player
    local wait = ctx.plan.workbenchWait
    if wait and ctx.now >= wait.at and ctx.now - wait.at < 2000 then
        ctx.cache.workbench = wait.need
        return nil, wait.reason
    end
    ctx.plan.workbenchWait = nil
    local object = station(ctx)
    if not object then return nil, "No available invention workbench in the search area." end
    local options, reason, tool = inspect(player, object)
    if not options then options = {} end
    local action, turn = pick(ctx, options)
    if not action then
        local needs, seen = {}, {}
        local function add(kind, why, limit)
            if not kind or seen[kind] then return end
            needs[#needs + 1] = {kind, why, limit}
            seen[kind] = true
        end
        add(materials(ctx, options.cost))
        for _, cost in ipairs(options.alternatives or {}) do add(materials(ctx, cost)) end
        if tool then add("benchTool:" .. tool, "Looking for " .. tool) end
        ctx.cache.workbench = needs
        local message = needs[1] and needs[1][2] or reason or "Lifestyle is waiting for the next workbench action."
        ctx.plan.workbenchWait = {at = ctx.now, reason = message, need = ctx.cache.workbench}
        return nil, message
    end
    return {object = object, action = action, turn = turn, label = "Invention workbench", noBook = true}
end

function Workbench.need(ctx)
    local needs = ctx.cache.workbench
    if not needs or #needs == 0 then return end
    -- Advance on an actual supply request, never on the intervening polls.
    local need = needs[1]
    for i, row in ipairs(needs) do
        if row[1] == ctx.lastRequested then need = needs[i % #needs + 1]; break end
    end
    return need[1], need[2], need[3]
end

function Workbench.step(ctx, setup)
    local object, player = setup.object, ctx.player
    local function progress()
        local data = object:getModData()
        local head = ISTimedActionQueue.getTimedActionQueue(player).queue[1]
        if head and head.obj == object and head.jobProgress then return head.jobProgress end
        return Num.of(data.progress, 0)
    end
    local data = object:getModData()
    local phase, project = data.workPhase, data.lsWkID
    return {phase = "inventing", message = "Working at the invention workbench.", unitMs = 15000,
        progress = progress,
        queue = function()
            local square = object:getSquare()
            if not square or not Find.permitted(player, square, "interact") then return end
            local options = inspect(player, object)
            local run = options and options[setup.action]
            if run then run() end
        end,
        done = function(cut)
            if not cut and setup.turn and object:getModData().lsWkID then ctx.plan.workbenchTurn = setup.turn % #order + 1 end
        end,
        units = function()
            local current = object:getModData()
            return (current.workPhase ~= phase or current.lsWkID ~= project) and 1 or 0
        end}
end

return Workbench
