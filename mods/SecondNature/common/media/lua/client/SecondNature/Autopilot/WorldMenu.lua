-- The right-click menu shows Second Nature where it applies and nowhere else:
--   idle            under Lifestyle's own Wellness entry, beside its actions
--   on a yoga mat   "practise here", because that is what the mat is for
--   a job running   on your survivor, because Wellness hides itself then
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Find = require "SecondNature/Core/Items/Find"
require "ISUI/ISContextMenu"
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
local UIMenu = require "SecondNature/Core/UI/Menu"
local Window = require "SecondNature/Autopilot/Window"
local Roam = require "SecondNature/Autopilot/Roam"
local GlassLoop = require "SecondNature/Autopilot/GlassLoop"

local Handles = require "SecondNature/Autopilot/Handles"
local Menu = Handles.WorldMenu or {}
Handles.WorldMenu = Menu

local function submenu(parent, option)
    local menu = ISContextMenu:getNew(parent)
    parent:addSubMenu(option, menu)
    return menu
end

local function stop(player) Jobs.stop(player, "menu") end

local function clickedSquare(worldobjects)
    for _, object in ipairs(worldobjects or {}) do
        local square = object.getSquare and object:getSquare()
        if square then return square end
    end
end

local function choose(player, job, fn, ...)
    log:event("ui.choose", {"job", job, "source", "menu"}, player)
    return fn(...)
end

-- Every menu here is filled through the core's (UI/Menu): each option with an icon of its own, and in the game's single-menu
-- mode the ways back to the menus above too. Appends `more` to `list`.
local function append(list, more)
    for _, entry in ipairs(more) do list[#list + 1] = entry end
    return list
end

local function fill(menu, player, entries)
    return UIMenu.fill(menu, entries, {playerIndex = player:getPlayerNum(), module = "autopilot"})
end

-- Every job not running (the chores in a submenu of their own), each with its icon; one that cannot start now is greyed
-- with why.
local function jobEntries(player, status) return Jobs.entries(player, status, {chores = "submenu"}) end

-- The glass loop's broken glass (GlassLoop.lua), offered only while the loop is turned on, and the roaming origin (plan 4.9):
-- where work that roams goes out from and comes back to.
local function placeEntries(player, worldobjects)
    local square = clickedSquare(worldobjects)
    local tiles = Options.roamDistance and Options.roamDistance() or 30
    local glass = Options.glassLoop()
    -- A crate, a tree or the water's edge gives the ground beside it (logs then go into that crate).
    local ground = square and Roam.standable(square)
    return {
        {id = "glassHere", label = "Use this broken glass for First Aid", icon = Look.menuIcon("glassHere"),
            when = function() return glass and square ~= nil and GlassLoop.hasGlass(square) end,
            tooltip = "The glass loop stands here, barefoot, and takes the glass out of your feet, when it is within the search radius on your floor.",
            run = function() choose(player, "glass-here", GlassLoop.pick, player, square) end},
        {id = "glassForget", label = "Forget the chosen broken glass", icon = "close",
            when = function() return glass and GlassLoop.chosen(player) ~= nil end,
            tooltip = "The glass loop uses the nearest broken glass within the search radius again.",
            run = function() choose(player, "glass-forget", GlassLoop.forget, player) end},
        {id = "roamHere", label = "Set roaming origin here", icon = Look.menuIcon("roamHere"),
            when = function() return square ~= nil end,
            disabled = not ground and "There is no ground to stand on here or beside it." or nil,
            tooltip = "Hauling logs, fishing nets, trap rounds, crops and animal care go out from here, up to " .. tiles
                .. " tiles, and come back. For the plan running now, and for later plans that start within " .. tiles .. " tiles of it.",
            run = function() choose(player, "roam-origin", Controller.setRoamOrigin, player, square) end},
        {id = "roamStart", label = "Roam from where the plan starts", icon = Look.menuIcon("roamStart"),
            when = function() return square ~= nil and Controller.roamChosen(player) end,
            tooltip = "Work that roams goes out from where its plan starts again.",
            run = function() choose(player, "roam-start", Controller.resetRoamOrigin, player) end},
        {id = "window", label = "Show window", icon = "window", run = function() Window.open(player) end},
    }
end

local function runningEntries(player, status, worldobjects)
    return append({
        {id = "stop", label = "Stop", icon = "stop", tooltip = "Your own actions and other mods' actions keep going.",
            run = function() stop(player) end},
        {id = "away", label = status.away and "I am back" or "I am going AFK", icon = status.away and "back" or "away",
            when = function() return status.mode == "recovery" end,
            tooltip = status.away and "Back to small help only." or "Full care from now on, and a warning if something would go wrong.",
            run = function() Controller.setAway(player, not status.away) end},
        {id = "switch", label = "Switch to", icon = "switch", children = function() return jobEntries(player, status) end},
    }, placeEntries(player, worldobjects))
end

local function root(context, player, status)
    for _, option in ipairs(context.options) do if option.secondNature then return nil end end
    local label = status.active and (Theme.brand .. ": " .. Jobs.title(status)) or Theme.brand
    local option = context:addOption(label, nil, nil)
    if not option then return nil end
    option.secondNature = true
    UIMenu.give(context, option, Theme.icon(status.active and Registry.icon(Registry.shown(status)) or Look.defaultIcon))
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
    UIMenu.give(wellness, option, Theme.icon(Look.defaultIcon))
    local offered = fill(submenu(wellness, option), player, append(jobEntries(player, status), placeEntries(player, worldobjects)))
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
        if Find.beside(here, object.getSquare and object:getSquare()) then return true end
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
        if menu then log:detail("ui.menu", {"place", "running", "offered", fill(menu, player, runningEntries(player, status, worldobjects))}, player) end
        return
    end
    local mat = matUnder(worldobjects)
    if mat and Controller.gates(player) and not player:hasTimedActions() then
        local menu = root(context, player, status)
        if menu then
            local ok, reason = Controller.check(player, "yoga")
            fill(menu, player, append({
                {id = "mat", label = "Train " .. Registry.title("yoga") .. " here", icon = Theme.icon(Registry.icon("yoga")),
                    disabled = not ok and (Look.plain(reason) or true) or nil, tooltip = "Walk onto this mat and start.",
                    run = function() practiseHere(player, "yoga", mat) end},
            }, placeEntries(player, worldobjects)))
            log:detail("ui.menu", {"place", "mat", "offered", "yoga", "blocked", not ok and reason or nil}, player)
        end
        return
    end
    -- Without Lifestyle there is no Wellness menu to sit beside; stand on our own.
    if not Options.generalMenu() and (ZenWellnessContextMenu or not onSurvivor(player, worldobjects)) then return end
    local menu = root(context, player, status)
    if menu then
        log:detail("ui.menu", {"place", "general", "offered", fill(menu, player, append(jobEntries(player, status), placeEntries(player, worldobjects)))}, player)
    end
end

return Menu
