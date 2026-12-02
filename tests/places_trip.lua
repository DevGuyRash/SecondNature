-- A supply trip across floors, through the real controller, real Nearby and real Places over the
-- several-floor building double. The engine (pathfinding, the queue, the loot window) is the
-- contract harness's explicit double: a walk puts the survivor on its target square, so what this
-- checks is the decision: where the trip goes, that it is allowed across floors, that the survivor
-- is brought home to the floor it left, and what is remembered when a container turns out empty.
AutoMindfulContractHarnessOnly=true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
AutoMindfulContractHarnessOnly=nil
local T,C,Q=AutoMindfulTest,AutoMindfulTest.controller,ISTimedActionQueue
local World=loadTest and loadTest("place_world.lua") or assert(loadfile("tests/place_world.lua"))()
-- The harness keeps a stand-in for Nearby; this suite wants the real one over its own world.
local stub=require "AutoMindful/Nearby"
package.loaded["AutoMindful/Nearby"]=nil
local real=require "AutoMindful/Nearby"
for key,value in pairs(real) do stub[key]=value end
package.loaded["AutoMindful/Nearby"]=stub
local Options=require "AutoMindful/Options"
local Places=require "AutoMindful/Places"
local ScoutMemory=require "AutoMindful/ScoutMemory"
Options.searchNearby=function() return true end
Options.searchRadius=function() return 10 end
SafeHouse={isSafehouseAllowInteract=function() return true end,isSafehouseAllowLoot=function() return true end}

local function hasHistory(p,kind) for _,name in ipairs(p.history) do if name==kind then return true end end return false end
local function walkCount(p) local n=0; for _,name in ipairs(p.history) do if name=="ISWalkToTimedAction" then n=n+1 end end return n end
-- A harness container standing in the world double: the same object the loot window, the supply
-- code and the place scan all see.
local function shelf(x,y,z,explored)
    local c=T.container(x,y)
    c.square=World.square(x,y,z)
    c.explored=explored~=false
    function c:isExplored() return self.explored end
    local object={kind="IsoObject",square=c.square,containers={c}}
    function object:getSquare() return self.square end
    function object:getMasterObject() return self end
    function object:hasWater() return false end
    function object:getContainerCount() return #self.containers end
    function object:getContainerByIndex(i) return self.containers[i+1] end
    c.square.objects[#c.square.objects+1]=object
    return c
end
-- The native walk is a boundary: it puts the survivor on its target square.
local walkSpeed=1
function getGameSpeed() return walkSpeed end
UIManager={getSpeedControls=function() return {SetCurrentGameSpeed=function(_,value) walkSpeed=value end} end}
BehaviorResult={Failed="Failed"}
ISWalkToTimedAction={new=function(_,p,square)
    local action=T.action(p,"ISWalkToTimedAction",function() if not p.pathBlocked then p.square=square end end)
    action.location=square
    function action:isValid() return walkSpeed<=2 end
    function action:start() end
    return action
end}
luautils={}
-- It goes to a free square beside the target on the target's own floor.
function luautils.walkAdj(p,square,keepActions)
    assert(keepActions)
    local target=World.square(square:getX()-1,square:getY(),square:getZ())
    Q.add(ISWalkToTimedAction:new(p,target))
    return true
end
local function newHouse()
    World.newWorld(); World.house()
    local h=World.houseData()
    h.pantryShelf.items,h.kitchenShelf.items,h.bathCabinet.items,h.atticBox.items={}, {}, {}, {}
    return h
end
local function survivor(x,y,z)
    local p=T.playerNew()
    p.square=World.square(x,y,z)
    p.sitting=true
    p.loadedSquares={}
    return p
end

-- ------------------------------------------------------------------ books directly beneath
do
    newHouse()
    local p=survivor(1,1,1); p.values.BOREDOM=40
    local origin=p:getSquare()
    local below=shelf(1,1,0)
    local book=T.add(below,T.item("Literature"))
    p.available={below}
    assert(C.start(p,"meditation",false))
    for _=1,40 do T.tick(p); if hasHistory(p,"Meditation") then break end end
    assert(hasHistory(p,"read") and hasHistory(p,"Meditation"),"the book on the floor below was read")
    assert(walkCount(p)>=2,"down to it and back up: "..walkCount(p).." walks")
    assert(p:getSquare()==origin and origin:getZ()==1,"training resumes at the original square, a floor up")
    assert(below:contains(book),"the borrowed book goes back to its shelf downstairs")
    C.stop(p)
end
print("PASS books directly beneath the survivor: a trip down the stairs, the book read and returned, home to the floor it left")

-- ------------------------------------------------------ food in a pantry a floor down
do
    newHouse()
    local p=survivor(1,1,1); p.values.HUNGER=.5
    local origin=p:getSquare()
    local pantry=shelf(6,1,0)
    local food=T.add(pantry,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={pantry}
    assert(C.start(p,"meditation",true))
    for _=1,60 do T.tick(p); if hasHistory(p,"eat") and p:getSquare()==origin then break end end
    assert(hasHistory(p,"eat"),"the food in the pantry one floor down was eaten")
    assert(p:getSquare()==origin,"and the survivor is back where it started, on the floor above")
    C.stop(p)
end
print("PASS food only in a pantry a floor down: a trip downstairs and back")

-- ----------------------------------- empty containers are decided, not looped on (MP client)
do
    newHouse()
    T.client=true
    local p=survivor(1,1,1); p.values.BOREDOM=40
    local origin=p:getSquare()
    -- Three unexplored cupboards in the bathroom. Each is opened by the game's own loot path (here
    -- the harness's refresh), which explores it; they hold nothing.
    local cupboards={shelf(6,1,1,false),shelf(7,1,1,false),shelf(8,1,1,false)}
    local requests=0
    p.available=cupboards
    local refresh=p.lootPage.refreshBackpacks
    p.lootPage.refreshBackpacks=function()
        refresh()
        for _,c in ipairs(p.nearby or {}) do
            if not c.explored then c.explored=true; requests=requests+1 end
        end
    end
    assert(C.start(p,"meditation",false))
    for _=1,160 do
        T.tick(p)
        if hasHistory(p,"Meditation") and p:getSquare()==origin and requests>=3 then break end
    end
    local state=C.stateFor(p)
    assert(requests==3,"each cupboard was requested once, never again: "..requests)
    for _,c in ipairs(cupboards) do assert(c.explored) end
    local record=state.scoutBackoff and state.scoutBackoff.literature
    assert(record and record.count==3,"the back-off counted the three distinct containers tried, once each")
    -- Looked empty, remembered, and none picked again as unknown.
    local verdicts=0
    for _ in pairs(state.scoutMemory.verdicts or {}) do verdicts=verdicts+1 end
    assert(verdicts==3,"each empty cupboard is remembered as looked empty: "..verdicts)
    local seen=real.scan(p,origin,10)
    assert(#seen.unknownTargets==0,"none of them is unknown any more")
    T.client=false
    C.stop(p)
end
print("PASS three empty cupboards on a client: each requested once, remembered as looked empty, none looped on")

-- ------------------------------------------ nothing known: the walk through the place's rooms
do
    local h=newHouse()
    -- A storeroom south of the hall whose ground has not loaded yet. Nothing in the loaded rooms has a book.
    local wing=World.room(h.rec,"storeroom",5,10,8,8,0,true)
    World.edge("door",7,9,7,10,0)
    local function loadWing() for y=10,17 do for x=5,12 do World.square(x,y,0).def=wing end end end
    local p=survivor(1,1,1); p.values.BOREDOM=40
    local origin=p:getSquare()
    assert(C.start(p,"meditation",false))
    local walks=0
    for _=1,60 do
        T.tick(p)
        local here=p:getSquare()
        -- Arriving beside the storeroom loads its ground, as walking toward unloaded ground does.
        if here:getZ()==0 and here:getY()>=8 then loadWing() end
        if hasHistory(p,"Meditation") then break end
    end
    local state=C.stateFor(p)
    local scope=Places.scope(origin,{mode="building"})
    local progress=Places.progress(state.scoutMemory,scope)
    assert(progress.legs>=1,"the survivor walked toward the unloaded storeroom")
    local summary=Places.summary(scope,progress)
    assert(summary.visited==summary.sections,"every section was looked at ("..summary.visited.."/"..summary.sections..")")
    assert(walkCount(p)>=2 and walkCount(p)<=6,"out, then home: not a round trip per section ("..walkCount(p)..")")
    assert(p:getSquare()==origin and origin:getZ()==1,"home, a floor up, before anything else")
    -- There is no book anywhere in the place, so Meditation is still blocked by boredom: the job says so and
    -- stops, rather than walking the rooms again and again.
    assert(not C.status(p).active and C.status(p).message:find("boredom",1,true),tostring(C.status(p).message))
    C.stop(p)
end
print("PASS nothing known in the loaded rooms: the survivor walks to the place's unloaded ground, looks, comes home and says so")
