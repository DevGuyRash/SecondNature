-- The right-click menu shows Second Nature where it applies and nowhere else:
--   idle            under Lifestyle's own Wellness entry, beside its actions
--   on a yoga mat   "practise here", because that is what the mat is for
--   a job running   on your survivor, because Wellness hides itself then
local Hooks = require "SecondNature/Core/Runtime/Hooks"
require "ISUI/ISContextMenu"
require "ISUI/ISToolTip"
require "ISMeditation/ZenWellnessContextMenu"
require "TimedActions/WalkToTimedAction"
local Controller = require "SecondNature/Autopilot/Controller"
local Jobs = require "SecondNature/Autopilot/Jobs"
local Registry = require "SecondNature/Autopilot/Registry"
local Grid = require "SecondNature/Autopilot/Grid"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Options = require "SecondNature/Autopilot/Options"
local Facts = require "SecondNature/Autopilot/WellnessFacts"
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local Icons = require "SecondNature/Core/UI/Menu"
local Window = require "SecondNature/Autopilot/Window"
local Roam = require "SecondNature/Autopilot/Roam"
local GlassLoop = require "SecondNature/Autopilot/GlassLoop"

local Handles = require "SecondNature/Autopilot/Handles"
local Menu = Handles.WorldMenu or {}
Handles.WorldMenu = Menu

local function tip(menu, option, title, text, blocked) Jobs.tip(menu, option, title, text, blocked) end

local function choose(player, job)
    log:event("ui.choose", {"job", job.id, "source", "menu"}, player)
    Jobs.launch(player, job.mode)
end

local function submenu(parent, option)
    local menu = ISContextMenu:getNew(parent)
    parent:addSubMenu(option, menu)
    return menu
end

local function fillJobs(menu, player, status)
    local jobs, unavailable = Jobs.list(player, status)
    local offered = {}
    -- Chores are many and rarely wanted: one entry opens them, each with its own icon.
    local chores = {}
    for _, job in ipairs(jobs) do if job.chore and not job.running then chores[#chores + 1] = job end end
    for _, job in ipairs(jobs) do
        if job.chore then
            -- (listed below, in their submenu)
        elseif not job.running then
            local option = menu:addOption(job.title, player, choose, job)
            if option then
                Icons.give(menu, option, job.id == "tier" and Look.menuIcon("tier") or Theme.icon(job.icon))
                if job.id == "tier" then
                    option.onSelect, option.target, option.param1 = nil, nil, nil
                    Jobs.fillTiers(submenu(menu, option), player, job.tiers)
                else
                    option.notAvailable = job.disabled
                    tip(menu, option, job.title, job.disabled and job.reason or job.sub, job.disabled)
                end
                offered[#offered + 1] = job.id .. (job.disabled and "(blocked: " .. tostring(job.reason) .. ")" or "")
            end
        end
    end
    if #chores > 0 then
        local group = menu:addOption("Chores", nil, nil)
        if group then
            Icons.give(menu, group, Look.menuIcon("chores"))
            local inner = submenu(menu, group)
            for _, job in ipairs(chores) do
                local option = inner:addOption(job.title, player, choose, job)
                if option then
                    Icons.give(inner, option, Theme.icon(job.icon))
                    option.notAvailable = job.disabled
                    tip(inner, option, job.title, job.disabled and job.reason or job.sub, job.disabled)
                    offered[#offered + 1] = "chores/" .. job.id .. (job.disabled and "(blocked: " .. tostring(job.reason) .. ")" or "")
                end
            end
        end
    end
    if unavailable then
        local option = menu:addOption(unavailable, nil, nil)
        if option then option.notAvailable = true; Icons.give(menu, option, "info") end
    end
    return table.concat(offered, ", ")
end

local function stop(player) Jobs.stop(player, "menu") end

local function clickedSquare(worldobjects)
    for _, object in ipairs(worldobjects or {}) do
        local square = object.getSquare and object:getSquare()
        if square then return square end
    end
end

local function roamHere(player, square)
    log:event("ui.choose", {"job", "roam-origin", "source", "menu"}, player)
    Controller.setRoamOrigin(player, square)
end

local function roamFromStart(player)
    log:event("ui.choose", {"job", "roam-start", "source", "menu"}, player)
    Controller.resetRoamOrigin(player)
end

local function glassHere(player, square)
    log:event("ui.choose", {"job", "glass-here", "source", "menu"}, player)
    GlassLoop.pick(player, square)
end

local function glassForget(player)
    log:event("ui.choose", {"job", "glass-forget", "source", "menu"}, player)
    GlassLoop.forget(player)
end

-- The glass loop's broken glass (GlassLoop.lua): offered only while the loop is turned on.
local function fillGlass(menu, player, square)
    if not Options.glassLoop() then return end
    if square and GlassLoop.hasGlass(square) then
        local here = Icons.give(menu, menu:addOption("Use this broken glass for First Aid", player, glassHere, square), Look.menuIcon("glassHere"))
        if here then tip(menu, here, "Use this broken glass for First Aid", "The glass loop stands here, barefoot, and takes the glass out of your feet, when it is within the search radius on your floor.") end
    end
    if GlassLoop.chosen(player) then
        local forget = Icons.give(menu, menu:addOption("Forget the chosen broken glass", player, glassForget), "close")
        if forget then tip(menu, forget, "Forget the chosen broken glass", "The glass loop uses the nearest broken glass within the search radius again.") end
    end
end

-- The roaming origin (plan 4.9): where work that roams goes out from and comes back to.
local function fillRoam(menu, player, worldobjects)
    local square = clickedSquare(worldobjects)
    fillGlass(menu, player, square)
    if not square then return end
    local tiles = Options.roamDistance and Options.roamDistance() or 30
    -- A crate, a tree or the water's edge gives the ground beside it (logs then go into that crate).
    local ground = Roam.standable(square)
    local here = Icons.give(menu, menu:addOption("Set roaming origin here", player, roamHere, square), Look.menuIcon("roamHere"))
    if here and ground then
        tip(menu, here, "Set roaming origin here", "Hauling logs, fishing nets, trap rounds, crops and animal care go out from here, up to " .. tiles
            .. " tiles, and come back. For the plan running now, and for later plans that start within " .. tiles .. " tiles of it.")
    elseif here then
        here.notAvailable = true
        tip(menu, here, "Set roaming origin here", "There is no ground to stand on here or beside it.", true)
    end
    if Controller.roamChosen(player) then
        local back = Icons.give(menu, menu:addOption("Roam from where the plan starts", player, roamFromStart), Look.menuIcon("roamStart"))
        if back then tip(menu, back, "Roam from where the plan starts", "Work that roams goes out from where its plan starts again.") end
    end
end

local function fillRunning(menu, player, status, worldobjects)
    local option = Icons.give(menu, menu:addOption("Stop", player, stop), "stop")
    if option then tip(menu, option, "Stop Second Nature", "Your own actions and other mods' actions keep going.") end
    if status.mode == "recovery" then
        local away = Icons.give(menu, menu:addOption(status.away and "I am back" or "I am going AFK", player, Controller.setAway, not status.away),
            status.away and "back" or "away")
        if away then tip(menu, away, "Autopilot", status.away and "Back to small help only." or "Full care from now on, and a warning if something would go wrong.") end
    end
    local switch = Icons.give(menu, menu:addOption("Switch to", nil, nil), "switch")
    local offered = switch and fillJobs(submenu(menu, switch), player, status) or ""
    fillRoam(menu, player, worldobjects)
    Icons.give(menu, menu:addOption("Show window", player, Window.open), "window")
    return offered
end

local function root(context, player, status)
    for _, option in ipairs(context.options) do if option.secondNature then return nil end end
    local label = status.active and (Theme.brand .. ": " .. Jobs.title(status)) or Theme.brand
    local option = context:addOption(label, nil, nil)
    if not option then return nil end
    option.secondNature = true
    Icons.give(context, option, Theme.icon(status.active and Registry.icon(Registry.shown(status)) or Look.defaultIcon))
    return submenu(context, option)
end

-- Idle: one entry inside Wellness. Lifestyle's own actions stay one click away.
function Menu.attach(context, player, worldobjects)
    if not player or player:isDead() then return end
    -- Recovery is often idle, and Wellness with it. The running entry has Stop.
    local status = Controller.status(player)
    if status.active or status.switching then return end
    local entries = ZenWellnessContextMenu.Options
    local function find(menu, seen)
        if not menu or seen[menu] then return nil end
        seen[menu] = true
        for _, option in ipairs(menu.options) do
            if option.secondNature then return nil, true end
            if option.param1 == entries.Yoga or option.param1 == entries.Meditation
                    or option.onSelect ~= nil and (option.onSelect == entries.Yoga.onAction or option.onSelect == entries.Meditation.onAction) then
                return menu
            end
        end
        for _, option in ipairs(menu.options) do
            if option.subOption then
                local found, present = find(menu:getSubMenu(option.subOption), seen)
                if found or present then return found, present end
            end
        end
    end
    local wellness = find(context, {})
    if not wellness then return end
    for _, option in ipairs(wellness.options) do if option.secondNature then return end end
    local option = wellness:addOption(Theme.brand, nil, nil)
    if not option then return end
    option.secondNature = true
    Icons.give(wellness, option, Theme.icon(Look.defaultIcon))
    local menu = submenu(wellness, option)
    local offered = fillJobs(menu, player, status)
    fillRoam(menu, player, worldobjects)
    Icons.give(menu, menu:addOption("Show window", player, Window.open), "window")
    log:detail("ui.menu", {"place", "wellness", "offered", offered}, player)
end

function Menu.install()
    if not ZenWellnessContextMenu or type(ZenWellnessContextMenu.doBuildMenu) ~= "function" then return end
    Hooks.wrap("autopilot", ZenWellnessContextMenu, "doBuildMenu", function(original, playerIndex, menu, ...)
        local worldobjects = ...
        local function finish(...)
            Menu.attach(menu, getSpecificPlayer(playerIndex), type(worldobjects) == "table" and worldobjects or nil)
            return ...
        end
        return finish(original(playerIndex, menu, ...))
    end, {id = "worldmenu.wellness"})
end

-- Lifestyle accepts a mat only with both halves in place: each half, its other
-- half and the side that one lies on, read from Lifestyle's getMat at build time.
local halves = Facts.yogaMats

local function spriteOf(object)
    local name = object and object.getSpriteName and object:getSpriteName()
    return type(name) == "string" and name or nil
end

local function has(square, sprite)
    local objects = square and square.getObjects and square:getObjects()
    if not objects then return false end
    for index = 0, objects:size() - 1 do
        local found = spriteOf(objects:get(index))
        if found and (found == sprite or sprite == nil and halves[found]) then return found end
    end
    return false
end

local function completeMat(square)
    local sprite = has(square)
    local half = sprite and halves[sprite]
    return half and square[half[2]] and has(square[half[2]](square), half[1]) and true or false
end

local function matUnder(worldobjects)
    for _, object in ipairs(worldobjects or {}) do
        local square = object.getSquare and object:getSquare()
        if square and completeMat(square) then return square end
    end
end

-- "On your survivor": the clicked square is theirs or touches it.
local function onSurvivor(player, worldobjects)
    local here = player:getSquare()
    if not here then return false end
    for _, object in ipairs(worldobjects or {}) do
        if Grid.adjacent(here, object.getSquare and object:getSquare()) then return true end
    end
    return false
end

local function practiseHere(player, mode, square)
    log:event("ui.choose", {"job", mode, "source", "mat"}, player)
    if player:getSquare() == square then Jobs.launch(player, mode); return end
    local walk = ISWalkToTimedAction:new(player, square)
    walk:setOnComplete(function() Jobs.launch(player, mode) end)
    ISTimedActionQueue.add(walk)
end

function Menu.fill(playerIndex, context, worldobjects, test)
    if test then return end
    local player = getSpecificPlayer(playerIndex)
    if not player or player:isDead() then return end
    local status = Controller.status(player)
    if status.active then
        if not Options.generalMenu() and not onSurvivor(player, worldobjects) then return end
        local menu = root(context, player, status)
        if menu then log:detail("ui.menu", {"place", "running", "offered", fillRunning(menu, player, status, worldobjects)}, player) end
        return
    end
    local mat = matUnder(worldobjects)
    if mat and Controller.gates(player) and not player:hasTimedActions() then
        local menu = root(context, player, status)
        if menu then
            local ok, reason = Controller.check(player, "yoga")
            local label = "Train " .. Registry.title("yoga") .. " here"
            local option = menu:addOption(label, player, practiseHere, "yoga", mat)
            if option then
                Icons.give(menu, option, Theme.icon(Registry.icon("yoga")))
                option.notAvailable = not ok
                tip(menu, option, label, not ok and Look.plain(reason) or "Walk onto this mat and start.", not ok)
            end
            fillRoam(menu, player, worldobjects)
            Icons.give(menu, menu:addOption("Show window", player, Window.open), "window")
            log:detail("ui.menu", {"place", "mat", "offered", "yoga", "blocked", not ok and reason or nil}, player)
        end
        return
    end
    -- Without Lifestyle there is no Wellness menu to sit beside; stand on our own.
    if not Options.generalMenu() and (ZenWellnessContextMenu or not onSurvivor(player, worldobjects)) then return end
    local menu = root(context, player, status)
    if menu then
        log:detail("ui.menu", {"place", "general", "offered", fillJobs(menu, player, status)}, player)
        fillRoam(menu, player, worldobjects)
        Icons.give(menu, menu:addOption("Show window", player, Window.open), "window")
    end
end

return Menu
