local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Bridge=require "KnoxAtlas/Bridge"
local player={}
local loot={isCollapsed=false,inventoryPane={isVisible=function() return true end,isReallyVisible=function() return true end},
    isVisible=function() return true end,isReallyVisible=function() return true end}
getSpecificPlayer=function() return player end
getPlayer=function() return nil end
getPlayerLoot=function() return loot end
instanceof=function(object,class) return object and object.nativeClass==class or false end
local settings={["memory.dwellSeconds"]=0,["memory.settleMs"]=0}
local rawMs,selectedSquare=0
getTimestampMs=function() return rawMs end
getGameTime=function() return {getWorldAgeHours=function() return 1 end} end
isGamePaused=function() return false end
getCell=function() return {getGridSquare=function(_,x,y,z)
    if selectedSquare and x==selectedSquare:getX() and y==selectedSquare:getY() and z==selectedSquare:getZ() then return selectedSquare end
end} end
local function poll(bridge)
    rawMs=rawMs+200;bridge.sessionMs=rawMs
    return bridge:inventoryObservation(settings).derivedSettledSample
end
local function vehicleFixture()
    local state={reads=0,removed=false}
    local square={getX=function() return 100 end,getY=function() return 200 end,getZ=function() return 0 end}
    local chunk={}
    square.getChunk=function() return chunk end
    local parent={nativeClass="BaseVehicle",getObjectIndex=function() return -1 end,getMovingObjectIndex=function() return 0 end,
        getCurrentSquare=function() return square end,isRemovedFromWorld=function() return state.removed end}
    local container={getType=function() return "TruckBed" end,getParent=function() return parent end,
        isVehiclePart=function() return true end,isInCharacterInventory=function() return false end,
        getItems=function() state.reads=state.reads+1;return {size=function() return 0 end} end}
    local part={getIndex=function() return 0 end,getVehicle=function() return parent end,getItemContainer=function() return container end}
    parent.getPartByIndex=function() return part end
    container.getVehiclePart=function() return part end
    square.getMovingObjects=function() return {parent} end
    state.square,state.parent,state.container,state.part=square,parent,container,part
    return state
end
local function open(state)
    local bridge=Bridge.new(0)
    bridge.scopeId="pure-mobile-world";bridge.gameHours=1
    selectedSquare=state.square
    loot.inventoryPane.inventory=state.container
    bridge:beginInspection(state.container)
    return bridge,poll(bridge)
end
for _,case in ipairs({
    {name="removed vehicle",change=function(f) f.removed=true end},
    {name="unavailable live flag",change=function(f) f.parent.isRemovedFromWorld=nil end},
    {name="unavailable moving membership",change=function(f) f.parent.getMovingObjectIndex=nil end},
    {name="stale moving slot",change=function(f) f.square.getMovingObjects=function() return {{}} end end},
    {name="unavailable current square",change=function(f) f.parent.getCurrentSquare=nil end},
    {name="detached native part",change=function(f) f.part.getItemContainer=function() return {} end end},
    {name="foreign native part",change=function(f) f.part.getVehicle=function() return {} end end},
    {name="unmounted native part",change=function(f) f.parent.getPartByIndex=function() return nil end end},
    {name="unverified parent class",change=function(f) f.parent.nativeClass="IsoObject" end},
}) do
    local fixture=vehicleFixture()
    case.change(fixture)
    local bridge,sample=open(fixture)
    assert(sample==nil and fixture.reads==0,case.name.." cannot inspect contents without live attachment and membership")
    assert(bridge.mobileInspection==nil and bridge.inspectionIntent==nil,case.name.." retains no active reference")
    bridge:shutdown()
end
local fixture=vehicleFixture()
local bridge,first=open(fixture)
assert(first and first.origin=="mobile" and first.containerKind=="vehicle")
assert(first.locator.x==100 and first.locator.y==200 and first.locator.generation==nil)
fixture.removed=true
bridge:advance()
assert(bridge.mobileInspection==nil and bridge.inspectionIntent==nil,"a removed flag releases the active native reference on the next tick")
fixture.removed=false
bridge:beginInspection(fixture.container)
local reopened=assert(poll(bridge))
assert(reopened.locator.replacementToken~=first.locator.replacementToken,"lost continuity cannot reuse a former observation identity")
loot.isCollapsed=true
bridge:advance()
assert(bridge.mobileInspection==nil and bridge.inspectionIntent==nil,"collapse cleanup runs even when sampling is disabled")
loot.isCollapsed=false
bridge:beginInspection(fixture.container)
player=nil
bridge:advance()
assert(bridge.mobileInspection==nil and bridge.inspectionIntent==nil,"player loss releases active references even when sampling is disabled")
bridge:shutdown()
local nested={getContainingItem=function() return {getWorldItem=function() return nil end} end}
loot.inventoryPane.inventory=nested
local unsupported=Bridge.new(0)
unsupported:beginInspection(nested)
assert(poll(unsupported)==nil and unsupported.mobileInspection==nil,
    "a nested bag without a directly verified world parent remains unavailable")
unsupported:shutdown()
player={}
for _,case in ipairs({
    {name="missing visibility getter"},
    {name="unknown visibility",method=function() return nil end},
    {name="disposed visibility getter",method=function() error("disposed native widget") end},
    {name="hidden visibility",method=function() return false end},
}) do
    loot.isVisible=case.method
    local hidden=vehicleFixture()
    local current,sample=open(hidden)
    assert(sample==nil and hidden.reads==0,case.name.." cannot authorize an inventory read")
    assert(current.mobileInspection==nil and current.inspectionIntent==nil,case.name.." retains no active reference")
    current:shutdown()
end
loot.isVisible=function() return true end
print("PASS pure mobile unavailable capability, removed state, attachment, membership and unsampled lifetime gaps")
