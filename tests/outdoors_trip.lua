-- A supply trip out of the building, through the real controller, Nearby, Places and Outdoors over the
-- several-floor building double with a door to the yard. The engine (pathfinding, the queue, the loot
-- window) is the contract harness's explicit double: a walk puts the survivor on its target square, so
-- what this checks is the decision: when the survivor goes out and when it waits, that it crouches both
-- ways and shuts the door behind it, takes what it needs in one visit, and what it does when something
-- followed it back in (the player here, the player away).
AutoMindfulContractHarnessOnly=true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
AutoMindfulContractHarnessOnly=nil
local T,C,Q=AutoMindfulTest,AutoMindfulTest.controller,ISTimedActionQueue
local World=loadTest and loadTest("place_world.lua") or assert(loadfile("tests/place_world.lua"))()
local stub=require "AutoMindful/Nearby"
package.loaded["AutoMindful/Nearby"]=nil
local real=require "AutoMindful/Nearby"
for key,value in pairs(real) do stub[key]=value end
package.loaded["AutoMindful/Nearby"]=stub
local Options=require "AutoMindful/Options"
local Recovery=require "AutoMindful/Recovery"
local Outdoors=require "AutoMindful/Outdoors"
Options.searchNearby=function() return true end
Options.searchRadius=function() return 10 end
local setting={trips="quiet",quietly=true}
Options.outdoorTrips=function() return setting.trips end
Options.moveQuietly=function() return setting.quietly end
SafeHouse={isSafehouseAllowInteract=function() return true end,isSafehouseAllowLoot=function() return true end}

local function count(p,kind) local n=0; for _,name in ipairs(p.history) do if name==kind then n=n+1 end end return n end
-- A container in the world double: the same object the loot window, the supply code and the place scan see.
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
local walkSpeed=1
function getGameSpeed() return walkSpeed end
UIManager={getSpeedControls=function() return {SetCurrentGameSpeed=function(_,value) walkSpeed=value end} end}
BehaviorResult={Failed="Failed"}
local standing={}
ISWalkToTimedAction={new=function(_,p,square)
    local action=T.action(p,"ISWalkToTimedAction",function() if not p.pathBlocked then p.square=square end end)
    action.location=square
    function action:isValid() return walkSpeed<=2 end
    function action:start() end
    return action
end}
-- The game's open-or-close action: it toggles whatever it is given.
local doorLog={}
ISOpenCloseDoor={new=function(_,p,door)
    local action=T.action(p,"ISOpenCloseDoor",function()
        doorLog[#doorLog+1]={x=p:getSquare():getX(),y=p:getSquare():getY(),crouched=p.sneaking==true}
    end)
    action.item=door
    return action
end}
luautils={}
function luautils.walkAdj(p,square,keepActions)
    assert(keepActions)
    Q.add(ISWalkToTimedAction:new(p,World.square(square:getX()-1,square:getY(),square:getZ())))
    return true
end

-- The world: the house, a door from the hall to the yard, a crate in the yard. Every container in the
-- house is empty; the only food is outside.
local zombies,daylight={}, 0.9
local function newYard()
    World.newWorld(); World.house()
    local h=World.houseData()
    h.pantryShelf.items,h.kitchenShelf.items,h.bathCabinet.items,h.atticBox.items={}, {}, {}, {}
    World.edge("door",9,7,10,7,0)
    local base=getCell
    function getCell()
        local cell=base()
        cell.getZombieList=function() return {size=function() return #zombies end,get=function(_,i) return zombies[i+1] end} end
        return cell
    end
    zombies={}
    getClimateManager=function() return {getDayLightStrength=function() return daylight end} end
    daylight=0.9
    return h
end
local function zombie(x,y)
    local z={x=x,y=y,z=0}
    function z:getX() return self.x end
    function z:getY() return self.y end
    function z:getZ() return self.z end
    function z:isDead() return false end
    zombies[#zombies+1]=z
    return z
end
local function survivor()
    local p=T.playerNew()
    p.square=World.square(7,7,0)       -- the hall, beside the way out
    p.sitting=true
    p.loadedSquares={}
    p.sneaking=false
    p.sneakLog={}
    function p:isSneaking() return self.sneaking end
    function p:setSneaking(value) self.sneaking=value; self.sneakLog[#self.sneakLog+1]=value end
    p.getX=function(self) return self:getSquare():getX()+0.5 end
    return p
end
local function begin(p,away)
    assert(C.start(p,"recovery",true))
    Recovery.setAway(p,C.stateFor(p),away)
end
-- The survivor's own clock: a quiet minute is a minute of ticks, however long the test is.
local function quiet(p,seconds)
    T.now=T.now+seconds*1000
    Outdoors.observe(p,T.now)
end
local function outside(p) return p:getSquare():getX()>=10 end

-- ------------------------------------------------------------------ away, quiet: out and back
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    local crate=shelf(12,7,0)
    local food=T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p); doorLog={}
    begin(p,true)
    Outdoors.observe(p,T.now)
    -- Not known to be quiet yet: this survivor has just been watched. Two minutes and a bit.
    for _=1,12 do T.tick(p) end
    assert(not outside(p) and count(p,"ISWalkToTimedAction")==0,"a fresh load is not known to be quiet: it stays in")
    quiet(p,125)
    local went,crouchedOut=false,nil
    for _=1,80 do
        T.tick(p)
        if outside(p) then went=true; crouchedOut=crouchedOut or p.sneaking end
        if went and p:getSquare()==origin then break end
    end
    assert(went,"after two quiet minutes with nobody watching, the food outside is fetched")
    assert(crouchedOut,"it crouches on the way out")
    assert(count(p,"eat")>=1 and p.values.HUNGER<.05,"and eats what it needs of it: "..p.values.HUNGER)
    assert(#crate.items==1,"returning the rest to the crate")
    assert(p:getSquare()==origin,"and comes back to where it started")
    assert(#doorLog==2,"the door is shut behind it going out and again coming in: "..#doorLog)
    assert(doorLog[1].x==10 and doorLog[2].x==9,"first from outside (10,7), then from inside (9,7): "..doorLog[1].x..","..doorLog[2].x)
    T.tick(p); T.tick(p)   -- the walk home ends, the trip is closed, the next update stands up
    assert(not p.sneaking,"standing again, since it was Second Nature that crouched")
    assert(p.sneakLog[1]==true and p.sneakLog[#p.sneakLog]==false and #p.sneakLog==2,"crouched once and stood once")
    C.stop(p)
end
print("PASS away and quiet for two minutes: out by the door, door shut behind, crouched, one visit, shut again, home")

-- ------------------------------------------------------------------ not quiet: it waits
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p)
    begin(p,true)
    Outdoors.observe(p,T.now)
    quiet(p,125)
    zombie(20,7)   -- heard, not seen: within 15 tiles of the survivor at (7,7)
    Outdoors.observe(p,T.now)
    zombie(20,7).x=40
    for _=1,25 do T.tick(p); assert(not outside(p),"a zombie heard nearby this minute keeps it in") end
    assert(count(p,"ISWalkToTimedAction")==0)
    local why=select(2,Outdoors.gate(p,T.now,"yard"))
    assert(why and why:find("seen or heard",1,true),tostring(why))
    -- A zombie far off was never heard: two quiet minutes after the last one and it goes.
    zombies[1].x,zombies[2].x=60,60
    quiet(p,125)
    local went=false
    for _=1,60 do T.tick(p); if outside(p) then went=true; break end end
    assert(went,"quiet again, it goes")
    C.stop(p)
end
print("PASS a zombie heard nearby keeps it indoors until two quiet minutes have passed")

-- ------------------------------------------------------------------ never, and always
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p)
    setting.trips="never"
    begin(p,true)
    Outdoors.observe(p,T.now); quiet(p,600)
    for _=1,25 do T.tick(p); assert(not outside(p),"never stays in however quiet it is") end
    C.stop(p)
    setting.trips="always"
    Outdoors.forget(p)
    p=survivor(); p.values.HUNGER=.5; p.available={crate}
    begin(p,true)
    local went=false
    for _=1,40 do T.tick(p); if outside(p) then went=true; break end end
    assert(went,"always goes without waiting for a quiet spell")
    C.stop(p)
    setting.trips="quiet"
end
print("PASS never stays in; always does not wait for a quiet spell")

-- ------------------------------------------------------------------ followed back in
-- The zombie turns up outside the door while it is out, or just as it has come back in.
for _,where in ipairs({"outside","inside"}) do
    for _,away in ipairs({false,true}) do
        newYard()
        local p=survivor(); p.values.HUNGER=.5; p.hungerMoodle=3
        local crate=shelf(12,7,0)
        T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
        p.available={crate}
        Outdoors.forget(p); doorLog={}
        begin(p,away)
        Outdoors.observe(p,T.now); quiet(p,125)
        local state=C.stateFor(p)
        local went,followed=false,false
        for _=1,120 do
            T.tick(p)
            if not away then Recovery.setAway(p,state,false) end
            if outside(p) then went=true end
            local ready=where=="outside" and count(p,"eat")>=1 or where=="inside" and #doorLog==2
            if went and ready and not followed then
                followed=true
                p.zombies=1
                zombie(p:getSquare():getX()+3,p:getSquare():getY())
            end
            if followed and state.shelter then break end
        end
        local label=where.." "..(away and "away" or "present")
        assert(went and followed and state.shelter,"it was followed and noticed: "..label)
        assert(state.shelter.present==(not away))
        local text
        for _,alert in ipairs(p.alerts) do if alert.detail:find("followed",1,true) then text=alert.detail end end
        assert(text,"it says so: "..label)
        if away then assert(text:find("Keeping still, out of sight",1,true),text)
        else assert(text:find("Shutting itself in a room",1,true),text) end
        assert(Outdoors.paused(p,T.now) and not Outdoors.gate(p,T.now,"yard"),"outdoor trips pause for a long while")
        assert(Outdoors.paused(p,T.now+19*60000) and not Outdoors.paused(p,T.now+21*60000),"for about twenty minutes")
        local before,doors=count(p,"ISWalkToTimedAction"),count(p,"ISOpenCloseDoor")
        for _=1,16 do T.tick(p) end
        if away then
            assert(count(p,"ISWalkToTimedAction")==before,"away: it keeps still, it does not lead the zombie anywhere: "..label)
            assert(C.status(p).message:find("Keeping still",1,true),C.status(p).message)
        else
            -- The pantry has one door, to the hall: in by it, shut behind. From outside the front door is shut first.
            assert(count(p,"ISOpenCloseDoor")>doors,"present: it shuts a door: "..label)
            local at=p:getSquare()
            assert(at:getX()==7 and at:getY()==4,"in the pantry, inside its door ("..at:getX()..","..at:getY().."): "..label)
            assert(not outside(p) and (where=="inside" or count(p,"ISOpenCloseDoor")>=doors+2),"the front door too, from outside: "..label)
        end
        C.stop(p)
    end
end
print("PASS followed back in or at the door: outdoor trips pause; the player here, it shuts itself in a room; away, it keeps still and alerts")

-- ------------------------------------------------------------------ crouching near zombies, indoors
for _,quietly in ipairs({true,false}) do
    newYard()
    World.edge("open",4,5,5,5,0)
    local p=survivor(); p.square=World.square(1,1,0)
    p.values.HUNGER=.8; p.hungerMoodle=4          -- dying: the way to known food is essential
    local pantry=shelf(6,1,0)
    T.add(pantry,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={pantry}
    setting.quietly=quietly
    Outdoors.forget(p)
    begin(p,true)
    p.zombies=1   -- one in view, through the window
    local crouched=false
    for _=1,80 do
        T.tick(p)
        if p.sneaking then crouched=true end
        if count(p,"eat")>=1 and p:getSquare():getX()<=2 then break end
    end
    assert(count(p,"ISWalkToTimedAction")>=1,"the trip to the pantry went ahead")
    assert(crouched==quietly,"indoors, a zombie in view: crouched exactly when the setting is on ("..tostring(crouched)..")")
    p.zombies=0
    for _=1,4 do T.tick(p) end
    assert(not p.sneaking,"standing again once none is in view")
    C.stop(p)
end
setting.quietly=true
print("PASS move quietly near zombies: crouched indoors while one is in view when the setting is on, never when off")

-- ------------------------------------------------------------------ a car beside the building
-- The car's trunk is behind a closed door. It is opened from beside the car (never from inside), with
-- the key when it is locked; what was opened is shut again; and the car's own wider quiet is waited for.
local carLog={}
ISPathFindAction={pathToVehicleArea=function(_,p,vehicle,area)
    return T.action(p,"ISPathFindAction",function() p.square=vehicle:getSquareForArea(area) end)
end}
ISUnlockVehicleDoor={new=function(_,p,part) return T.action(p,"ISUnlockVehicleDoor",function() part.leaf.locked=false; carLog[#carLog+1]="unlock" end) end}
ISOpenVehicleDoor={new=function(_,p,vehicle,part) return T.action(p,"ISOpenVehicleDoor",function()
    if not part.leaf.locked then part.leaf.open=true end; carLog[#carLog+1]="open" end) end}
ISCloseVehicleDoor={new=function(_,p,vehicle,part) return T.action(p,"ISCloseVehicleDoor",function() part.leaf.open=false; carLog[#carLog+1]="close" end) end}
local function newCar(x,y)
    local center,area=World.square(x,y,0),World.square(x+1,y,0)
    local vehicle={id=9,parts={}}
    function vehicle:getId() return self.id end
    function vehicle:getSquare() return self.center end
    function vehicle:getCurrentAbsoluteSpeedKmHour() return 0 end
    function vehicle:getPartCount() return #self.parts end
    function vehicle:getPartByIndex(i) return self.parts[i+1] end
    function vehicle:getPartById(id) return self.doorPart and self.doorPart:getId()==id and self.doorPart or nil end
    function vehicle:getPassengerDoor() return nil end
    function vehicle:getSquareForArea() return self.area end
    function vehicle:getKeyId() return 1234 end
    function vehicle:canAccessContainer() return not self.doorPart or self.doorPart.leaf.open end
    vehicle.center,vehicle.area=center,area
    function center:getVehicleContainer() return vehicle end
    function area:getVehicleContainer() return vehicle end
    local leaf={open=false,locked=false}
    function leaf:isOpen() return self.open end
    function leaf:isLocked() return self.locked end
    local door={leaf=leaf}
    function door:getId() return "TrunkDoor" end
    function door:getDoor() return self.leaf end
    function door:getInventoryItem() return {} end
    function door:getVehicle() return vehicle end
    vehicle.doorPart=door
    local c=T.container(x+1,y)
    c.square=area
    function c:isExplored() return true end
    local part={id="TruckBed",container=c}
    function part:getVehicle() return vehicle end
    function part:getId() return self.id end
    function part:getArea() return "TruckBed" end
    function part:getIndex() return 0 end
    function part:getItemContainer() return self.container end
    function part:isInventoryItemUninstalled() return false end
    function part:getContainerCapacity() return 50 end
    function part:getContainerSeatNumber() return 0 end
    function part:getInventoryItem() return {} end
    function c:getVehiclePart() return part end
    vehicle.parts={part}
    T.add(c,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    return vehicle,leaf,c
end
local function carWorld(x,y)
    newYard()
    local vehicle,leaf,c=newCar(x,y)
    local base=getCell
    function getCell()
        local cell=base()
        cell.getVehicles=function() return {iterator=function()
            local done=false
            return {hasNext=function() return not done end,next=function() done=true; return vehicle end}
        end} end
        return cell
    end
    return vehicle,leaf,c
end
local function carTrip(p,c,quietSeconds,key,ticks)
    p.available={c}
    p.inventory.haveThisKeyId=function(_,id) return key==id and {} or nil end
    Outdoors.forget(p); doorLog={}; carLog={}
    begin(p,true)
    Outdoors.observe(p,T.now); quiet(p,quietSeconds)
    local origin,went=p:getSquare(),false
    for _=1,ticks or 80 do
        T.tick(p)
        if outside(p) then went=true end
        if went and p:getSquare()==origin then break end
    end
    return went
end
do
    local vehicle,leaf,c=carWorld(12,7)
    local p=survivor(); p.values.HUNGER=.5
    -- 150 quiet seconds is enough for the yard but not for a car: the check for cars is wider.
    assert(not carTrip(p,c,150,nil,25),"two and a half quiet minutes (and a few seconds) are not enough for a car")
    C.stop(p)
    vehicle,leaf,c=carWorld(12,7)
    p=survivor(); p.values.HUNGER=.5
    assert(carTrip(p,c,185),"three quiet minutes are")
    assert(carLog[1]=="open" and carLog[#carLog]=="close" and #carLog==2,"opened from beside the car, shut again: "..table.concat(carLog,","))
    assert(count(p,"eat")>=1 and p.values.HUNGER<.05 and #c.items==1,"it ate what it needed from the trunk and put the rest back")
    assert(#doorLog==2,"and shut the building's door behind it both ways")
    assert(p:getSquare():getX()==7,"home again")
    C.stop(p)
end
print("PASS a car beside the building: the wider quiet is waited for; the trunk is opened from beside it and shut again")

do
    -- Locked: left alone without its key, unlocked and opened with it.
    local vehicle,leaf,c=carWorld(12,7)
    leaf.locked=true
    local p=survivor(); p.values.HUNGER=.5
    assert(not carTrip(p,c,185),"a locked car without its key is left alone")
    assert(#carLog==0)
    C.stop(p)
    vehicle,leaf,c=carWorld(12,7); leaf.locked=true
    p=survivor(); p.values.HUNGER=.5
    assert(not carTrip(p,c,185,999),"another car's key does not open it")
    C.stop(p)
    vehicle,leaf,c=carWorld(12,7); leaf.locked=true
    p=survivor(); p.values.HUNGER=.5
    assert(carTrip(p,c,185,1234),"with its own key it goes")
    assert(carLog[1]=="unlock" and carLog[2]=="open" and carLog[#carLog]=="close",table.concat(carLog,","))
    assert(count(p,"eat")>=1)
    C.stop(p)
end
print("PASS a locked car: only with its own key, unlocked from beside it before it is opened")

do
    -- Out of reach: the car is farther from the doors than the setting.
    local function moved(vehicle,c)
        vehicle.center=World.square(24,7,0)
        vehicle.area=World.square(25,7,0)
        c.square=vehicle.area
    end
    Options.vehicleDistance=function() return 10 end
    local vehicle,leaf,c=carWorld(12,7)
    moved(vehicle,c)
    local far=survivor(); far.values.HUNGER=.5
    assert(not carTrip(far,c,300),"a car 15 tiles from the doors is out of scope at 10")
    C.stop(far)
    Options.vehicleDistance=function() return 20 end
    vehicle,leaf,c=carWorld(12,7)
    moved(vehicle,c)
    far=survivor(); far.values.HUNGER=.5
    assert(carTrip(far,c,300),"and in scope at 20")
    C.stop(far)
    Options.vehicleDistance=nil
end
print("PASS cars within the vehicle distance of the doors are in scope, farther ones are not")

-- ------------------------------------------------------------------ the building next door
do
    for _,searchNext in ipairs({false,true}) do
        newYard()
        World.yard(10,0,14,9,0)
        local rec=World.record(15,4,5,5)
        World.room(rec,"shop",15,4,5,5,0)
        local p=survivor(); p.values.HUNGER=.5
        local origin=p:getSquare()
        local shelfNext=shelf(17,6,0)
        T.add(shelfNext,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
        p.available={shelfNext}
        Options.searchBuildings=function() return searchNext end
        Outdoors.forget(p); doorLog={}
        begin(p,true)
        Outdoors.observe(p,T.now); quiet(p,200)
        local went=false
        for _=1,100 do
            T.tick(p)
            if p:getSquare():getX()>=10 then went=true end
            if went and p:getSquare()==origin then break end
        end
        if searchNext then
            assert(went and count(p,"eat")>=1,"on: the next building is searched, by going out")
            assert(#doorLog==2 and p:getSquare()==origin,"the door shut behind it going out and coming in, and home")
        else
            assert(not went and count(p,"eat")==0,"off by default: only the building the survivor is in")
        end
        C.stop(p)
        Options.searchBuildings=nil
    end
end
print("PASS the building next door: only when the option is on, by going outside, shutting the door behind")

-- ---------------------------------------------------- a walk past twice the radius is out of reach
do
    newYard()
    World.yard(10,0,14,40,0)
    Options.searchRadius=function() return 5 end
    local p=survivor(); p.values.HUNGER=.5
    p.sitting=false          -- already on its feet: the walk is the first thing in the queue
    local origin=p:getSquare()
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p)
    local Log=require "AutoMindful/Log"
    local event,rejections,rejection=Log.event,0,nil
    Log.event=function(pl,name,...)
        if name=="trip.reject" then rejections=rejections+1; for i=1,select("#",...),2 do if select(i,...)=="reason" then rejection=select(i+1,...) end end end
        return event(pl,name,...)
    end
    begin(p,true)
    Outdoors.observe(p,T.now); quiet(p,200)
    local state=C.stateFor(p)
    -- The crate is 5 tiles away by the line and the path winds on: a tile a tick, down the yard and away. The
    -- walk never completes by itself; the survivor is carried along it.
    local steps,seen,y=0,0,7
    for _=1,60 do
        T.tick(p,false)
        local head=Q.getTimedActionQueue(p).queue[1]
        if state.excursion and state.excursion.stage=="outbound" and head then
            seen=seen+1
            if seen>=2 then   -- the first update has to see it standing still, as it does
                if p:getSquare():getX()<10 then p.square=World.square(p:getSquare():getX()+1,7,0)
                else y=y+1; p.square=World.square(10,y,0); steps=steps+1 end
            end
        elseif steps>0 then break end   -- no longer on its way out
    end
    Log.event=event
    Options.searchRadius=function() return 10 end
    assert(steps>=8 and y<40,"it set out and was walking away from the crate: "..steps)
    assert(count(p,"eat")==0,"the crate was 5 tiles away by the line and far more by the way: out of reach")
    assert(rejections==1 and rejection=="route-too-long","the target is set aside, with the reason: "..tostring(rejection))
    for _=1,14 do
        T.tick(p)
        if p:getSquare()==origin and not state.excursion then break end
    end
    assert(p:getSquare()==origin and not state.excursion,"and the survivor goes back where it started")
    C.stop(p)
end
print("PASS a walk more than twice the search radius long puts the target out of reach")
