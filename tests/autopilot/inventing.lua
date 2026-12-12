-- Exercise the registry and station adapter against the provider's option contracts.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
S.game()
local entry = require("SecondNature/Autopilot/Registry").get("inventing")
local check, eq = S.check, S.eq
check(entry and not entry.offer(), "no workbench without Lifestyle")
local bench, data, own = {}, {}, {}
local inv = {getItemCount = function() return 2 end}
local player = {getPlayerNum = function() return 0 end, getInventory = function() return inv end,
    getDescriptor = function() return {getForename = function() return "Alex" end, getSurname = function() return "Lee" end} end,
    getModData = function() return {invData = own} end}
local square = {}
local station = {getSquare = function() return square end, getModData = function() return data end,
    getSprite = function() return {getProperties = function() return {get = function(_, key)
        if key == "CustomName" then return "Invention" end
        return "Station"
    end} end} end}
local head = {}
ISTimedActionQueue = {getTimedActionQueue = function() return {queue = head} end}
ISContextMenu = {getNew = function() error("do not open a context menu") end}
local original = ISContextMenu.getNew
InventionsMenu = {workbench = bench}
HiddenSkills = {getSkill = function(who, skill)
    eq(who, player); eq(skill, "Inventing")
    return {2, 15, 50}
end}
local art = false
function LSGetContextOptions()
    if not art then return {} end
    return {{customname = "Invention", groupname = "Station", contextname = bench}}
end
LSUtil = {walkToFront = function(_, obj) return obj == station end, getObjSpriteName = function() return "station" end, getItemDrainable = function() return false end,
    getItem = function() return false end, hasItem = function() return false end}
LSInv = {getWorkbenchEmptySprite = function() return data.lsWkID and "empty" end}
local Stations = require "SecondNature/Autopilot/Stations"
function Stations.near(who, state, kind, identify)
    eq(who, player)
    local match = identify(station)
    match.square = square
    local blocked = {getModData = function() return {} end, getSquare = station.getSquare}
    return {{object = blocked, square = square}, match}
end
function Stations.distance() return 1 end
local Find = require "SecondNature/Core/Items/Find"
function Find.permitted() return true end
local selected, enabled, complete = nil, true, false
function bench.onBeginInventOption() selected = "invent" end
function bench.onWorkAction(params) selected = params[2] end
function bench.onScrapProject(get) assert(get, "never scrap a project"); selected = "get" end
function bench.doBuildMenu(_, menu)
    local m = ISContextMenu:getNew(menu)
    if not data.lsWkID then m:addOption("new", {}, bench.onBeginInventOption); return end
    if not complete then
        local option = m:addOptionOnTop("continue", {1, data.workType}, bench.onWorkAction)
        option.notAvailable = not enabled
    end
    m:addOption("collect or scrap", complete, bench.onScrapProject)
end
local ctx = {player = player, plan = {}, state = {}, cache = {}, now = 100}
local method = entry.methods[1]
check(not entry.offer() and not entry.progress(player), "no workbench or skill when Art is off")
art = true
check(entry.offer() and entry.admit(player))
check(not entry.needs, "workbench does not depend on Wellness")
eq(entry.progress(player).fraction, 0.3)
local function run()
    local setup = assert(method.choose(ctx))
    eq(setup.object, station, "skip the blocked bench")
    local step = method.step(ctx, setup)
    step.queue()
    eq(ISContextMenu.getNew, original)
    return step
end
run()
eq(selected, "invent")
data.author, data.lsWkID, own.lsWkID = "Alex Lee", 4, 4
for _, typeName in ipairs({"Invention", "Research", "Production"}) do
    data.workType = typeName
    local step = run()
    eq(selected, typeName)
    head[1] = {obj = station, jobProgress = 53}
    eq(step.progress(), 53, "a long workbench phase still has a heartbeat")
    head[1] = nil
end
enabled = false
data.workCost = {["Base.Wire"] = 5}
check(not method.choose(ctx))
local want, _, count = entry.need(ctx)
eq(want, "workbench:Base.Wire")
eq(count, 3, "scout for the missing three wires")
ctx.now, complete = 3000, true
run()
eq(selected, "get")
data.author = "Someone Else"
check(not method.choose(ctx), "leave another survivor's project alone")
ctx.now = 6000
data.lsWkID, own.lsWkID = nil, nil
function bench.onProductionUI() LSProductionMenu:new() end
function bench.doBuildMenu(_, menu) menu:addOption("production", {}, bench.onProductionUI) end
LSProductionMenu = {new = function()
    return {knownInventions = {}, knownToys = {{group = "Toys"}}, researchBtn = {},
        onInvPanelConfirm = function(self)
            self.productionSL = {items = {
                {item = {data = {}, cost = {["Base.Plank"] = 1}}},
                {item = {data = {}, cost = {["Base.ScrapMetal"] = 2}}}}}
        end,
        onScrollClick = function(self) self.researchBtn.enable = true end}
end}
function inv:getItemCount() return 0 end
check(not method.choose(ctx))
eq(entry.need(ctx), "workbench:Base.Plank")
ctx.lastRequested = "workbench:Base.Plank"
eq(entry.need(ctx), "workbench:Base.ScrapMetal", "try the other toy after looking for planks")
eq(entry.need(ctx), "workbench:Base.ScrapMetal", "a poll is not a new search")
S.pass("Inventing, research and production, hidden progress and scouting")
