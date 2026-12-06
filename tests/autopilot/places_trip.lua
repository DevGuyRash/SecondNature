-- A supply trip across floors, through the real controller, real Nearby and real Places over the
-- several-floor building double. The engine (pathfinding, the queue, the loot window) is the
-- contract harness's explicit double: a walk puts the survivor on its target square, so what this
-- checks is the decision: where the trip goes, that it is allowed across floors, that the survivor
-- is brought home to the floor it left, and what is remembered when a container turns out empty.
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil
local T,C,Q=SecondNatureTest,SecondNatureTest.controller,ISTimedActionQueue
local World=loadTest and loadTest("autopilot/place_world.lua") or assert(loadfile("tests/autopilot/place_world.lua"))()
-- The harness keeps a stand-in for Nearby; this suite wants the real one over its own world.
local stub=require "SecondNature/Autopilot/Nearby"
package.loaded["SecondNature/Autopilot/Nearby"]=nil
local real=require "SecondNature/Autopilot/Nearby"
for key,value in pairs(real) do stub[key]=value end
package.loaded["SecondNature/Autopilot/Nearby"]=stub
local Options=require "SecondNature/Autopilot/Options"
local Recovery=require "SecondNature/Autopilot/Recovery"
local Places=require "SecondNature/Core/World/Places"
local Explore=require "SecondNature/Autopilot/Explore"
local Hints=require "SecondNature/Core/World/Memory/Hints"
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

local function firstReturn(p,mode,afterTick,advance)
    local origin=p:getSquare()
    assert(C.start(p,mode,true))
    if mode=="recovery" then Recovery.setAway(p,C.stateFor(p),true) end
    local downstairs=false
    for _=1,100 do
        (advance or T.tick)(p)
        if afterTick then afterTick() end
        if p:getSquare():getZ()==0 then downstairs=true end
        if downstairs and p:getSquare()==origin then return end
    end
    error("the survivor did not go downstairs and return to the original upstairs tile")
end

-- An upstairs survivor eats three small eggs downstairs, checks the unopened
-- cupboards for reading, and returns the borrowed book before going home once.
for _,client in ipairs({false,true}) do
    T.client=client
    newHouse()
    local p=survivor(1,1,1)
    p.values.HUNGER,p.values.BOREDOM=.28125,40
    local fridge,empty,books=shelf(8,1,0),shelf(5,1,0,false),shelf(2,1,0,false)
    p.available={fridge,empty,books}
    for _=1,3 do T.add(fridge,T.item("Food",{fullType="Base.Egg",hunger=-.09375,baseHunger=-.09375,calories=70})) end
    local book
    local refresh=p.lootPage.refreshBackpacks
    function p.lootPage.refreshBackpacks()
        refresh()
        for _,c in ipairs(p.nearby or {}) do
            if not c.explored then
                c.explored=true
                if c==books then book=T.add(books,T.item("Literature",{boredom=-40})) end
            end
        end
    end
    firstReturn(p,"recovery")
    assert(#fridge.items==0 and math.abs(p.values.HUNGER)<.000001,"all three eggs eaten on the first trip")
    assert(empty.explored and book and books:contains(book) and hasHistory(p,"read"),"scouted both cabinets, read and returned the book before the first trip home")
    assert(walkCount(p)==4,"three downstairs stops and one return")
    C.stop(p)
    T.client=false
end
print("PASS three eggs from the downstairs fridge, two cupboard inspections and a borrowed book on a single trip")

-- In B42 multiplayer, the client stopped the eating action after the server
-- removed the egg and changed hunger from .32377 to .23332. No perform fired.
for _,result in ipairs({"applied","hunger-later","item-later","too-late","hunger-only","item-only","calories-only","never-started"}) do
    T.client=true
    newHouse()
    local p=survivor(1,1,1)
    p.values.HUNGER,p.values.BOREDOM=.32377,45
    local fridge,books=shelf(8,1,0),shelf(2,1,0)
    p.available={fridge,books}
    for _=1,3 do T.add(fridge,T.item("Food",{fullType="Base.Egg",hunger=-.091,baseHunger=-.091,calories=70})) end
    local book=T.add(books,T.item("Literature",{boredom=-40,data={literatureTitle="Fixture novel"}}))
    local meals=0
    local pending
    firstReturn(p,"recovery",nil,function()
        T.tick(p,false)
        -- Deliver the second server update only after the controller has already polled.
        if pending and T.now>=pending.at then pending.apply(); pending=nil end
        local head=Q.getTimedActionQueue(p).queue[1]
        if not head then return end
        if head.Type=="eat" then
            meals=meals+1
            assert(p.inventory:contains(head.item) and p:getSquare():getZ()==0)
            local debit=function() T.remove(p.inventory,head.item) end
            local relief=function() p.values.HUNGER=p.values.HUNGER-.09045 end
            if result=="item-later" then pending={at=T.now+1000,apply=debit}
            elseif result~="hunger-only" then debit() end
            if result=="calories-only" then p.calories=p.calories+70
            elseif result=="hunger-later" then pending={at=T.now+1000,apply=relief}
            elseif result=="too-late" then pending={at=T.now+3000,apply=relief}
            elseif result~="item-only" then relief() end
            if result=="never-started" then function head:isStarted() return false end end
            head:stop()
        else head:perform() end
    end)
    if result=="applied" or result=="hunger-later" or result=="item-later" then
        assert(meals==3 and #fridge.items==0 and math.abs(p.values.HUNGER-.05242)<.000001,
            "use the remaining eggs before the first return, without eating past hunger")
        assert(p.values.BOREDOM==5 and books:contains(book) and walkCount(p)==3,
            "read and return the separate book downstairs before the single walk home")
    else
        assert(meals==1 and p.values.BOREDOM==45 and not hasHistory(p,"read") and walkCount(p)==2,
            result..": a stopped action needs both the selected portion and its own need relieved")
    end
    C.stop(p)
    T.client=false
end
print("PASS stopped multiplayer intake needs a started action, the selected portion and matching relief to continue downstairs")

-- "untitled": a crossword or word search carries neither a title nor a print-media ID. The stock read
-- consumes it (ISReadABook), so the server's finish shows as the item gone; boredom alone proves nothing
-- ("untitled-kept": boredom fell, perhaps a panic reset, but the item is still there: not a finished read).
for _,case in ipairs({"title","no-title","printed","other-print","untitled","untitled-kept"}) do
    local printed=case=="printed" or case=="other-print"
    local received=case=="title" or case=="printed" or case=="untitled"
    T.client=true
    newHouse()
    local p=survivor(1,1,1)
    p.values.HUNGER,p.values.BOREDOM=.25,55
    local fridge,books=shelf(8,1,0),shelf(2,1,0)
    p.available={fridge,books}
    local food=T.add(fridge,T.item("Food",{hunger=-.5,baseHunger=-.5}))
    local function reading(id)
        local untitled=case=="untitled" or case=="untitled-kept"
        local data=printed and {printMedia={id=id}} or not untitled and {literatureTitle=id} or nil
        return T.add(books,T.item("Literature",{boredom=-20,data=data}))
    end
    local first,second=reading("Fixture one"),reading("Fixture two")
    local reads=0
    firstReturn(p,"recovery",nil,function()
        T.tick(p,false)
        local head=Q.getTimedActionQueue(p).queue[1]
        if not head then return end
        if head.Type=="eat" then
            assert(head.item==food)
            food.hunger,p.values.HUNGER=-.25,.0006
            head:stop()
        elseif head.Type=="read" then
            local current
            for _,item in ipairs(p.inventory.items) do
                if item.kind=="Literature" then current=item end
            end
            assert(current)
            reads=reads+1
            if printed then p.printRead[received and current.data.printMedia.id or "Another newspaper"]=true
            elseif received and current.data and current.data.literatureTitle then p.read[current.data.literatureTitle]=T.nights end
            if case=="untitled" then T.remove(p.inventory,current) end
            p.values.BOREDOM=p.values.BOREDOM-20
            head:stop()
        else head:perform() end
    end)
    assert(fridge:contains(food) and food.hunger==-.25 and p.values.HUNGER==.0006,
        "return the half-eaten food, with the planned portion and hunger change replicated before stop")
    if case=="untitled" then
        -- Nothing marks an untitled read as done, so with boredom still due it may read again: what
        -- matters is that the outing carried on after the stopped read instead of going home.
        assert(reads==2 and not books:contains(first) and not books:contains(second),"an untitled read the server finished counts: reads="..reads)
        assert(p.values.BOREDOM==15)
    else
        assert(reads==(received and 2 or 1) and books:contains(first) and books:contains(second),
            "continue after a stopped reading only when the game confirms the selected title or print media ID: "..case.." reads="..reads)
        assert(p.values.BOREDOM==(received and 15 or 35) and walkCount(p)==3)
    end
    C.stop(p)
    T.client=false
end
print("PASS stopped half-portion at the fridge, then stopped readings with matching and missing title and print media records, and untitled ones")

-- Finishing the first fridge does not end the trip when the next food is
-- across the kitchen. The book's smaller effect leaves a second book useful.
do
    newHouse()
    local p=survivor(1,1,1)
    p.values.HUNGER,p.values.BOREDOM=.375,55
    local fridge,pantry=shelf(2,1,0),shelf(8,1,0)
    p.available={fridge,pantry}
    for _,c in ipairs({fridge,pantry,pantry}) do T.add(c,T.item("Food",{hunger=-.125,baseHunger=-.125})) end
    local first=T.add(pantry,T.item("Literature",{boredom=-20,data={literatureTitle="One"}}))
    local second=T.add(pantry,T.item("Literature",{boredom=-20,data={literatureTitle="Two"}}))
    firstReturn(p,"meditation")
    assert(walkCount(p)==3,"two downstairs stops and one return")
    assert(p.values.HUNGER==0 and p.values.BOREDOM==15,"three portions eaten and two different books read")
    assert(pantry:contains(first) and pantry:contains(second) and #pantry.items==2,"both books returned to their shelf")
    C.stop(p)
end
print("PASS food from two downstairs stops and two books read and returned before the first trip home")

do
    newHouse()
    local p=survivor(1,1,1)
    p.values.HUNGER=.375
    local fridge,drinks=shelf(8,1,0),shelf(2,1,0)
    p.available={fridge,drinks}
    for _=1,3 do T.add(fridge,T.item("Food",{hunger=-.125,baseHunger=-.125})) end
    T.add(drinks,T.water({thirst=-.5}))
    local thirsty=false
    firstReturn(p,"recovery",function()
        if not thirsty and hasHistory(p,"eat") then p.values.THIRST=.25; thirsty=true end
    end)
    assert(thirsty and p.values.HUNGER==0 and p.values.THIRST==0)
    assert(walkCount(p)==3,"finish the eggs in reach before walking to the drink, then go home once")
    C.stop(p)
end
print("PASS thirst developing at the fridge adds a stop after the remaining eggs without retracing the route")

do
    newHouse()
    local p=survivor(1,1,1)
    p.values.HUNGER=.75
    local fridge=shelf(6,1,0)
    p.available={fridge}
    for _=1,10 do T.add(fridge,T.item("Food",{hunger=-.0625,baseHunger=-.0625})) end
    firstReturn(p,"recovery")
    assert(walkCount(p)==2 and #fridge.items==2 and p.values.HUNGER==.25,
        "after eight helpful small servings, finish this outing even though more food remains")
    C.stop(p)
end
print("PASS an ample fridge still has a bounded outing and exact return")

do
    local house=newHouse()
    local wing=World.room(house.rec,"storeroom",5,10,8,8,0,true)
    World.edge("door",7,9,7,10,0)
    local p=survivor(1,1,1)
    p.values.BOREDOM=40
    local drinks=shelf(2,1,0)
    local bottle=T.add(drinks,T.water({thirst=-.5}))
    p.available={drinks}
    local reached=false
    firstReturn(p,"meditation",function()
        if not reached and p:getSquare():getZ()==0 and p:getSquare():getY()>=8 then
            reached=true
            for y=10,17 do for x=5,12 do World.square(x,y,0).def=wing end end
            p.values.THIRST=.25
        end
    end)
    assert(reached and hasHistory(p,"drink") and p.values.THIRST==0,"when the last room has no book, get the drink before going upstairs")
    assert(drinks:contains(bottle) and bottle.fluid.amount==.5,"return the half-full bottle to the downstairs cabinet")
    C.stop(p)
end
print("PASS a room search ending without a book still gets a downstairs drink before returning home")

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
    for _ in pairs(state.hints.verdicts or {}) do verdicts=verdicts+1 end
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
    local progress=Explore.progress(state.hints,scope)
    assert(progress.legs>=1,"the survivor walked toward the unloaded storeroom")
    local summary=Explore.summary(scope,progress)
    assert(summary.visited==summary.sections,"every section was looked at ("..summary.visited.."/"..summary.sections..")")
    assert(walkCount(p)>=2 and walkCount(p)<=6,"out, then home: not a round trip per section ("..walkCount(p)..")")
    assert(p:getSquare()==origin and origin:getZ()==1,"home, a floor up, before anything else")
    -- There is no book anywhere in the place, so Meditation is still blocked by boredom: the job says so and
    -- stops, rather than walking the rooms again and again.
    assert(not C.status(p).active and C.status(p).message:find("boredom",1,true),tostring(C.status(p).message))
    C.stop(p)
end
print("PASS nothing known in the loaded rooms: the survivor walks to the place's unloaded ground, looks, comes home and says so")

-- ================================================================ review findings

-- 1. A search for a supply (an unopened container, a walk through the rooms) is never essential, even
-- at Critical hunger; the way to known food for someone dying is.
do
    newHouse()
    local p=survivor(1,1,1); p.hungerMoodle=4
    local state={recovery=true,pending={{}},excursion={stage="outbound",kind="food",target={key="food:1:1:0"}}}
    assert(Recovery.optionalWork(p,state)==false,"the way to known food for someone dying cannot wait")
    state.excursion.target={key="unknown:6:1:1",unknown=true}
    assert(Recovery.optionalWork(p,state)==true,"an unopened container can wait for safety")
    state.excursion.target={key="unknown:explore:x",unknown=true,explore={}}
    assert(Recovery.optionalWork(p,state)==true,"so can a walk through the rooms")
    state.excursion.target={key="food:1:1:0"}; state.excursion.exploring=true
    assert(Recovery.optionalWork(p,state)==false,"but a leg of that walk to food it has confirmed is the way to known food: essential at Critical")
end
print("PASS exploration and unknown-target legs are optional work that stops on danger; a leg to confirmed food is not")

-- 2. A trip parked upstairs is still resumed when the survivor is now on another floor of the same place.
do
    newHouse()
    local p=survivor(1,1,1)
    local state={excursion={origin={x=1,y=1,z=1},stage="outbound",target={key="k"}}}
    Recovery.parkTrip(state)
    assert(state.parkedTrip and not state.excursion)
    p.square=World.square(1,1,0)   -- downstairs, the same building
    Recovery.unparkTrip(p,state)
    assert(state.excursion and state.excursion.origin.z==1 and state.excursion.stage=="resume-home",
        "the way back to the upstairs origin is kept")
    local other={excursion={origin={x=1,y=1,z=1},stage="outbound",target={key="k"}}}
    Recovery.parkTrip(other)
    p.square=World.square(11,1,0)  -- the yard: not the building
    Recovery.unparkTrip(p,other)
    assert(not other.excursion,"home is wherever they are now when they left the building")
end
print("PASS a parked trip resumes across floors of one place")

-- 3. Home streamed out is not home gone: walk toward its coordinates, do not stop the job.
do
    newHouse()
    local p=survivor(1,1,0)
    assert(C.start(p,"meditation",false))
    local state=C.stateFor(p)
    state.excursion={origin={x=1,y=1,z=1},kind="literature",stage="resume-home",target={key="k",square=World.square(1,1,0)},
        outing={served={},learned={},turns=0,radius=10}}
    World.world().cells["1:1:1"]=nil          -- the home tile has streamed out
    T.tick(p,false)
    assert(C.status(p).active,"the job goes on: "..tostring(C.status(p).message))
    local walk
    for _,action in ipairs(Q.getTimedActionQueue(p).queue) do if action.Type=="ISWalkToTimedAction" then walk=action end end
    assert(walk and walk.location:getX()==1 and walk.location:getY()==1 and walk.location:getZ()==1,
        "a walk toward the unloaded origin's coordinates, a floor up")
    C.stop(p)
end
print("PASS an unloaded origin is walked back toward, not given up on")

-- 4. Idle looking inside works in single player, and a second waypoint of one walk keeps its admission on a client.
do
    newHouse()
    T.client=false
    local p=survivor(1,1,1); p.values.BOREDOM=40
    local cup=shelf(6,1,1,false); p.available={cup}
    assert(C.start(p,"recovery",true))
    local state=C.stateFor(p)
    Recovery.setAway(p,state,true)
    assert(C.lookInside(p,state,40)==true,"single player looks into an unopened container too")
    C.stop(p)
end
print("PASS looking inside is not limited to multiplayer clients")
do
    local h=newHouse()
    T.client=true
    -- Two storerooms south of the hall whose ground has not loaded: two waypoints, one walk.
    local a=World.room(h.rec,"storeroomA",5,10,8,8,0,true)
    local b=World.room(h.rec,"storeroomB",13,10,8,8,0,true)
    World.edge("door",7,9,7,10,0); World.edge("door",12,13,13,13,0)
    local function load(room,x0,y0) for y=y0,y0+7 do for x=x0,x0+7 do World.square(x,y,0).def=room end end end
    local p=survivor(1,1,0); p.values.BOREDOM=40
    assert(C.start(p,"recovery",true))
    local state=C.stateFor(p)
    Recovery.setAway(p,state,true)
    local loadedA,loadedB,wentHome=false,false,false
    for _=1,120 do
        T.tick(p)
        local here=p:getSquare()
        -- Home between the two waypoints would mean the walk ended after the first.
        if loadedA and not loadedB and here:getX()==1 and here:getY()==1 then wentHome=true end
        if here:getZ()==0 and here:getY()>=8 then load(a,5,10); loadedA=true end
        if here:getZ()==0 and here:getY()>=11 and here:getX()>=6 then load(b,13,10); loadedB=true end
        if not C.status(p).active then break end
    end
    assert(loadedA and loadedB and not wentHome,"one walk, two waypoints, no trip home between them")
    local scope=Places.scope(World.square(1,1,0),{mode="building"})
    local progress=Explore.progress(state.hints,scope)
    assert(progress.legs>=2,"the walk went on to a second waypoint on a client: legs="..progress.legs)
    local summary=Explore.summary(scope,progress)
    assert(summary.visited==summary.sections,"both storerooms were looked at: "..summary.visited.."/"..summary.sections)
    C.stop(p)
    T.client=false
end
print("PASS on a client the walk through the rooms keeps its admission past the first waypoint")
-- At Critical hunger with nothing known, the walk is admitted while the survivor is desperate; that
-- admission holds for its later waypoints too (the second storeroom holds the food).
do
    local h=newHouse()
    T.client=true
    local a=World.room(h.rec,"storeroomA",5,10,8,8,0,true)
    local b=World.room(h.rec,"storeroomB",13,10,8,8,0,true)
    World.edge("door",7,9,7,10,0); World.edge("door",12,13,13,13,0)
    local function load(room,x0,y0) for y=y0,y0+7 do for x=x0,x0+7 do World.square(x,y,0).def=room end end end
    local p=survivor(1,1,0); p.values.HUNGER,p.hungerMoodle=.95,4
    assert(C.start(p,"recovery",true))
    local state=C.stateFor(p)
    Recovery.setAway(p,state,true)
    local loadedA,loadedB,wentHome,stocked=false,false,false,false
    for _=1,160 do
        T.tick(p)
        local here=p:getSquare()
        if loadedA and not loadedB and here:getX()==1 and here:getY()==1 then wentHome=true end
        if here:getZ()==0 and here:getY()>=8 then load(a,5,10); loadedA=true end
        if here:getZ()==0 and here:getY()>=11 and here:getX()>=6 then
            load(b,13,10); loadedB=true
            if not stocked then stocked=true; T.add(shelf(17,14,0),T.item("Food")) end
        end
        if not C.status(p).active then break end
    end
    assert(loadedA,"the walk at Critical started")
    assert(loadedB and not wentHome,"and went on to the second storeroom without a trip home between")
    C.stop(p)
    T.client=false
end
print("PASS at Critical the walk keeps the admission it started with past the first waypoint")

-- 6. A container that looked empty is looked at once more when due: not rejected by its first visit. The
-- recheck sends no request of its own: the game's server answers RequestItemsForContainer only for a container
-- it has not explored (RequestItemsForContainerPacket.processServer, B42.22.2), so asking again would be noise.
do
    newHouse()
    T.client=true
    local p=survivor(1,1,1); p.values.BOREDOM=40
    local cup=shelf(6,1,1,false)
    local asked=0
    function cup:requestServerItemsForContainer() asked=asked+1 end
    p.available={cup}
    local refresh=p.lootPage.refreshBackpacks
    p.lootPage.refreshBackpacks=function()
        refresh()
        for _,c in ipairs(p.nearby or {}) do if not c.explored then c.explored=true end end   -- the game's own request, which explores it
    end
    assert(C.start(p,"meditation",false))
    local state=C.stateFor(p)
    for _=1,60 do T.tick(p) end
    local key,record
    for k,v in pairs(state.hints.verdicts or {}) do key,record=k,v end
    assert(record and record.looks==1,"looked empty once")
    assert(asked==0,"the first look asks nothing of the server by itself")
    assert(not (state.travelRejected and state.travelRejected["unknown:"..key]),"a decided container is not also rejected until navigation changes")
    -- Ten minutes later it is due.
    T.now=T.now+11*60*1000
    C.stop(p)
    p.available={cup}
    assert(C.start(p,"meditation",false))
    for _=1,80 do T.tick(p) end
    local again=C.stateFor(p).hints.verdicts[key]
    assert(again and again.looks==2,"the due recheck was visited: looks="..tostring(again and again.looks))
    assert(asked==0,"and sent no request the server would ignore: "..asked)
    C.stop(p)
    T.client=false
end
print("PASS a due recheck of a container that looked empty is admitted, with no request the server would ignore")

-- ------------------------------------------------------------------ where the Supplies tab says it looks
-- The plan's wording: indoors the place ("in this building", its floors, or this floor or room), and
-- the radius only outdoors. The house's stairs reach the cellar, the ground floor and the first floor
-- (the attic is ladder-only), so a whole-building search from the bedroom spans 3 floors.
do
    newHouse()
    local scope=Options.searchScope
    local p=survivor(1,1,1)
    local report=C.prepare(p,false,true,true)
    assert(report.place and report.place.short=="This building",tostring(report.place and report.place.short))
    assert(report.message:find("Known in this building, on 3 floors: ",1,true),report.message)
    assert(not report.message:find("within 10 tiles",1,true),"no radius indoors")
    Options.searchScope=function() return "floor" end
    report=C.prepare(p,false,true,true)
    assert(report.place.short=="This floor" and report.message:find("Known on this floor: ",1,true),report.message)
    Options.searchScope=function() return "room" end
    report=C.prepare(p,false,true,true)
    assert(report.place.short=="This room" and report.message:find("Known in this room: ",1,true),report.message)
    Options.searchScope=scope
    p.square=World.square(11,1,0)
    report=C.prepare(p,false,true,true)
    assert(report.place.short=="Within 10 tiles" and report.message:find("Known within 10 tiles: ",1,true),report.message)
end
print("PASS the Supplies tab names the place it searches indoors, and the radius only outdoors")

-- The column heading names only what is counted: "This building" does not stand for a rain barrel or a shop next door.
do
    local Supplies=require "SecondNature/Autopilot/Supplies"
    local area={radius=10,scope={mode="building",floors={0,1}},food={},water={},literature={},pain={},waterSources={},unknownTargets={}}
    assert(Supplies.place(area).short=="This building" and Supplies.place(area).phrase=="in this building, on 2 floors")
    area.food={{}}
    assert(Supplies.place(area).short=="This building","indoor stock only: the building")
    area.food={{outdoor=true}}
    assert(Supplies.place(area).short=="This building +","stock in the yard or a car is more than the building")
    assert(#Supplies.place(area).short<=16,"the heading fits its column")
    assert(Supplies.place(area).phrase=="in this building, on 2 floors, and the yard or cars outside","the summary says what")
    area.scope.mode="floor"
    assert(Supplies.place(area).phrase=="on this floor, and the yard or cars outside","the yard is not said to be off the floor it may be on")
    area.scope.mode="building"
    area.food={{outdoor=true,building="a"},{outdoor=true,building="b"},{outdoor=true,building="a"}}
    local both=Supplies.place(area)
    assert(both.short=="This building +" and both.phrase=="in this building, on 2 floors, and 2 nearby buildings","other buildings: "..both.phrase)
    area.water={{outdoor=true}}
    assert(Supplies.place(area).short=="This building +" and Supplies.place(area).phrase=="in this building, on 2 floors, and 2 nearby buildings, and the yard or cars outside",
        Supplies.place(area).phrase)
    area.food,area.water={},{}
    area.neighbours={{},{}}
    assert(Supplies.place(area).short=="This building","buildings searched but nothing of theirs counted are not named")
end
print("PASS the Supplies heading names the yard, cars and other buildings only when they are in the numbers")

-- Unloaded ground outside is not warned about when the survivor is indoors and never goes out.
do
    newHouse()
    local Supplies=require "SecondNature/Autopilot/Supplies"
    local p=survivor(1,1,0)
    local area={radius=10,scope={mode="building",floors={0}},food={},water={},literature={},pain={},waterSources={},
        unknownTargets={},unloadedSquares=3,unloadedOutside=3,potentialBulk=0,cooldownLiterature=0,containerCount=0}
    local function unloaded(report) for _,w in ipairs(report.warnings) do if w:find("not loaded",1,true) then return true end end return false end
    local before=Options.outdoorTrips
    Options.outdoorTrips=function() return "quiet" end
    assert(unloaded(Supplies.report(p,true,true,area)),"going out is allowed: ground that is not loaded may hold supplies")
    Options.outdoorTrips=function() return "never" end
    assert(not unloaded(Supplies.report(p,true,true,area)),"never: the yard is not part of what is searched, so no warning about it")
    area.unloadedOutside=0        -- the same three squares, inside the building
    assert(unloaded(Supplies.report(p,true,true,area)),"never hides only what is outside: unloaded indoor ground still warns")
    Options.outdoorTrips=before
end
print("PASS no warning about unloaded ground outside when trips are never")
