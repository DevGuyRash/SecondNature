-- A supply trip out of the building, through the real controller, Nearby, Places and Outdoors over the
-- several-floor building double with a door to the yard. The engine (pathfinding, the queue, the loot
-- window) is the contract harness's explicit double: a walk puts the survivor on its target square, so
-- what this checks is the decision: when the survivor goes out and when it waits, that it crouches both
-- ways and shuts the door behind it, takes what it needs in one visit, and what it does when something
-- followed it back in (the player here, the player away).
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil
local T,C,Q=SecondNatureTest,SecondNatureTest.controller,ISTimedActionQueue
local World=loadTest and loadTest("autopilot/place_world.lua") or assert(loadfile("tests/autopilot/place_world.lua"))()
local stub=require "SecondNature/Autopilot/Nearby"
package.loaded["SecondNature/Autopilot/Nearby"]=nil
local real=require "SecondNature/Autopilot/Nearby"
for key,value in pairs(real) do stub[key]=value end
package.loaded["SecondNature/Autopilot/Nearby"]=stub
local Options=require "SecondNature/Autopilot/Options"
local Recovery=require "SecondNature/Autopilot/Recovery"
local Outdoors=require "SecondNature/Autopilot/Outdoors"
local Danger,Body=require "SecondNature/Core/Safety/Danger",require "SecondNature/Core/Body/Body"
-- Autopilot's rungs of the safety ladder, registered as its install does in the game.
require("SecondNature/Autopilot/Shelter").install()
Options.searchNearby=function() return true end
Options.searchRadius=function() return 10 end
local setting={trips="quiet",quietly=true}
Options.outdoorTrips=function() return setting.trips end
Options.moveQuietly=function() return setting.quietly end
SafeHouse={isSafehouseAllowInteract=function() return true end,isSafehouseAllowLoot=function() return true end}

local function doorBetween(x1,y1,x2,y2,z) return World.square(x1,y1,z or 0):getDoorTo(World.square(x2,y2,z or 0)) end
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
    function object:getObjectName() return "IsoObject" end
    function object:getSprite()
        return {getName=function() return "crate_01" end, getProperties=function() return {get=function() return nil end} end}
    end
    function c:getParent() return object end
    function object:getContainerCount() return #self.containers end
    function object:getContainerByIndex(i) return self.containers[i+1] end
    c.square.objects[#c.square.objects+1]=object
    return c
end
local walkSpeed=1
function getGameSpeed() return walkSpeed end
UIManager={getSpeedControls=function() return {SetCurrentGameSpeed=function(_,value) walkSpeed=value end} end}
BehaviorResult={Failed="Failed"}
-- A walk is the survivor carried tile by tile (as the game samples it), a closed door opened as it goes through;
-- another floor, a jump. The game's door action toggles: its guard (Outdoors.closeDoor) is what is under test.
-- The way between the regions of the test world goes through its doors: hall to yard at (9,7)|(10,7), yard to the
-- shop next door at (14,7)|(15,7).
local gates={{9,7,10,7},{14,7,15,7}}
local function region(x) return x<=9 and 0 or x<=14 and 1 or 2 end
local function stepTo(p,square)
    local at=p:getSquare()
    local x,y,z=at:getX(),at:getY(),at:getZ()
    local trip=function() local st=C.stateFor(p); return st.active and st.excursion end
    local tx,ty,tz=square:getX(),square:getY(),square:getZ()
    -- Another floor: the stairs are not modelled, the survivor is on the other floor at the same place.
    -- (Down at once, up at the end: the doors are on the ground floor.)
    local final=square
    if z>tz then z=tz; p.square=World.square(x,y,z) elseif z<tz then tz=z; square=World.square(square:getX(),square:getY(),z) end
    local points,r1,r2={},region(x),region(tx)
    if r1<r2 then for g=r1+1,r2 do points[#points+1]={gates[g][1],gates[g][2]}; points[#points+1]={gates[g][3],gates[g][4]} end
    elseif r1>r2 then for g=r1,r2+1,-1 do points[#points+1]={gates[g][3],gates[g][4]}; points[#points+1]={gates[g][1],gates[g][2]} end end
    points[#points+1]={tx,ty}
    if trip() then Outdoors.watchDoors(p,trip()) end
    for _,point in ipairs(points) do
        while x~=point[1] or y~=point[2] do
            local nx,ny=x,y
            if x~=point[1] then nx=x+(point[1]>x and 1 or -1) else ny=y+(point[2]>y and 1 or -1) end
            local from,to=World.square(x,y,z),World.square(nx,ny,z)
            local door=from:isDoorTo(to) and from:getDoorTo(to)
            -- The pathfinder opens a door a step before the crossing (checkDoorHoppableWindow): sampled in between.
            if door and not door.open then
                door.open=true
                if p.haltAtDoor==x then p.haltAtDoor=nil; return end       -- stopped between the opening and the crossing
            end
            p.square=to
            if trip() then Outdoors.watchDoors(p,trip()) end
            -- (A pause on the first tile inside, once: the next look at the world is made from there.)
            if p.pauseAt==nx then p.pauseAt=nil; return end
            x,y=nx,ny
        end
    end
    p.square=final
end
ISWalkToTimedAction={new=function(_,p,square)
    local action=T.action(p,"ISWalkToTimedAction",function() if not p.pathBlocked then stepTo(p,square) end end)
    action.location=square
    function action:isValid() return walkSpeed<=2 end
    function action:start() end
    return action
end}
-- The game's open-or-close action: it toggles whatever it is given.
local doorLog={}
ISOpenCloseDoor={new=function(_,p,door)
    local action
    action=T.action(p,"ISOpenCloseDoor",function()
        local was=door:IsOpen()
        action:complete()
        if was and not door:IsOpen() then
            doorLog[#doorLog+1]={x=p:getSquare():getX(),y=p:getSquare():getY(),crouched=p.sneaking==true}
            if p.onDoorShut then p.onDoorShut() end
        end
    end)
    action.item=door
    function action:complete() self.item:ToggleDoor(self.character) return true end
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
    local left=seconds
    while left>0 do
        local step=math.min(left,10)
        T.now=T.now+step*1000; Danger.quietFor(Body.of(p),T.now); left=left-step
    end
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
    Danger.quietFor(Body.of(p),T.now)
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
    Danger.quietFor(Body.of(p),T.now)
    quiet(p,125)
    zombie(20,7)   -- heard, not seen: within 15 tiles of the survivor at (7,7)
    Danger.quietFor(Body.of(p),T.now)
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
    Danger.quietFor(Body.of(p),T.now); quiet(p,600)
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
        Danger.quietFor(Body.of(p),T.now); quiet(p,125)
        local state=C.stateFor(p)
        local went,followed,walks0,doors0=false,false,0,0
        for _=1,120 do
            T.tick(p)
            if not away then Recovery.setAway(p,state,false) end
            if outside(p) then went=true end
            local ready=where=="outside" and count(p,"eat")>=1 or where=="inside" and #doorLog==2
            if went and ready and not followed then
                followed=true
                walks0,doors0=count(p,"ISWalkToTimedAction"),count(p,"ISOpenCloseDoor")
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
        local at0=p:getSquare()
        for _=1,16 do T.tick(p) end
        local at=p:getSquare()
        assert(not outside(p),"inside, whichever way it was followed: "..label)
        assert(not doorBetween(9,7,10,7):IsOpen(),"with the front door shut behind it: "..label)
        if away then
            assert(at==p:getSquare() and C.status(p).message:find("Keeping still",1,true),"away: it keeps still: "..label.." "..C.status(p).message)
            assert(p.sneaking,"crouched, out of sight: "..label)
        else
            -- The pantry has one door, to the hall: in by it, shut behind.
            assert(at:getX()==7 and at:getY()==4,"in the pantry, inside its door ("..at:getX()..","..at:getY().."): "..label)
            assert(not doorBetween(7,4,7,5):IsOpen(),"and its door shut: "..label)
        end
        C.stop(p)
    end
end
print("PASS followed back in or at the door: outdoor trips pause; the player here, it shuts itself in a room; away, it keeps still and alerts")

-- Away and followed in: the ladder, not a five-minute timer. It keeps still while the follower is near, however long,
-- is released a minute after it is gone, and leaves the game if the follower keeps coming (engaged for 3 seconds).
for _,mode in ipairs({"gone","stays","comes"}) do
    newYard()
    local p=survivor(); p.values.HUNGER=.5; p.hungerMoodle=3
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,125)
    local state=C.stateFor(p)
    local quits=0
    function getCore() return {quit=function() quits=quits+1 end} end
    function getPlayer() return p end
    local went,followed=false,false
    for _=1,120 do
        T.tick(p)
        if outside(p) then went=true end
        if went and count(p,"eat")>=1 and not followed then
            followed=true
            p.zombies=1
            zombie(p:getSquare():getX()+3,p:getSquare():getY())
        end
        if followed and state.shelter then break end
    end
    assert(state.shelter and not state.shelter.present,"away: it noticed the follower: "..mode)
    for _=1,16 do T.tick(p) end
    if mode=="gone" then
        for _,z in ipairs(zombies) do z.x=200 end
        p.zombies=0
        for _=1,50 do T.tick(p) end
        assert(state.shelter,"fifty seconds after it went, still held")
        for _=1,20 do T.tick(p) end
        assert(not state.shelter and quits==0,"a minute after the danger it is released, and nobody leaves")
    elseif mode=="stays" then
        for _=1,400 do T.tick(p) end
        assert(state.shelter and quits==0,"a follower that stays in view for six minutes: still held, not released at five")
    else
        p.chasing=1
        for _=1,2 do T.tick(p) end
        assert(quits==0,"two seconds")
        for _=1,3 do T.tick(p) end
        assert(quits==1,"engaged for three seconds: it leaves")
    end
    getCore,getPlayer=nil,nil
    C.stop(p)
end
print("PASS followed in while away: held until the danger passes, and it leaves if it keeps coming")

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
-- The game's actions do their work in complete(); Outdoors may end one early without that.
ISUnlockVehicleDoor={new=function(_,p,part)
    local a
    a=T.action(p,"ISUnlockVehicleDoor",function() a:complete() end)
    function a:complete() part.leaf.locked=false; carLog[#carLog+1]="unlock"; return true end
    return a
end}
ISOpenVehicleDoor={new=function(_,p,vehicle,part)
    local a
    a=T.action(p,"ISOpenVehicleDoor",function() a:complete() end)
    function a:complete() if not part.leaf.locked then part.leaf.open=true end; carLog[#carLog+1]="open"; return true end
    return a
end}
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
    function vehicle:getScriptName() return "Base.CarNormal" end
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
    function door:getArea() return "TruckBed" end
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
    Danger.quietFor(Body.of(p),T.now); quiet(p,quietSeconds)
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
    assert(#doorLog==2,"and shut the building door behind it both ways: "..#doorLog)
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
        World.edge("door",14,7,15,7,0)
        local rec=World.record(15,4,5,5)
        World.room(rec,"shop",15,4,5,5,0)
        local p=survivor(); p.values.HUNGER=.5
        local origin=p:getSquare()
        local shelfNext=shelf(17,7,0)
        T.add(shelfNext,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
        p.available={shelfNext}
        Options.searchBuildings=function() return searchNext end
        Outdoors.forget(p); doorLog={}
        begin(p,true)
        Danger.quietFor(Body.of(p),T.now); quiet(p,200)
        local went=false
        for _=1,100 do
            T.tick(p)
            if p:getSquare():getX()>=10 then went=true end
            if went and p:getSquare()==origin then break end
        end
        if searchNext then
            assert(went and count(p,"eat")>=1,"on: the next building is searched, by going out")
            assert(#doorLog==3 and p:getSquare()==origin and not doorBetween(9,7,10,7):IsOpen() and not doorBetween(14,7,15,7):IsOpen(),"its own door out, the shop's door and its own again coming in, all shut, and home: "..#doorLog.." at "..p:getSquare():getX()..","..p:getSquare():getY())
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
    local logger=require("SecondNature/Core/Runtime/Log").module("autopilot")
    local rejections,rejection=0,nil
    logger.event=function(self,name,fields,pl)
        if name=="trip.reject" then rejections=rejections+1; for i=1,#fields,2 do if fields[i]=="reason" then rejection=fields[i+1] end end end
        return getmetatable(self).__index.event(self,name,fields,pl)
    end
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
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
    logger.event=nil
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

-- ======================================================================= after the reviews
local Hints=require "SecondNature/Core/World/Memory/Hints"
local function doorBetween(x1,y1,x2,y2,z) return World.square(x1,y1,z or 0):getDoorTo(World.square(x2,y2,z or 0)) end

-- A remembered yard crate is still outside: the setting, and the shutting of the door, apply to it as to one just found.
for _,mode in ipairs({"never","always"}) do
    newYard()
    local p=survivor(); p.values.HUNGER=.5; p.hungerMoodle=3
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p); doorLog={}
    setting.trips=mode
    begin(p,true)
    local state=C.stateFor(p)
    state.hints=state.hints or {}
    local object=crate.square.objects[#crate.square.objects]
    local instance=instanceof
    function instanceof(item,kind) if kind=="IsoObject" then return item~=nil and item.kind=="IsoObject" end return instance(item,kind) end
    local seeded=Hints.remember(state.hints,{kind="food",object=object,square=crate.square,container=crate},T.now)
    assert(seeded,"seeded")
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local went=false
    for _=1,60 do T.tick(p); if p:getSquare():getX()>=10 then went=true end end
    if mode=="never" then
        assert(not went and count(p,"eat")==0,"outdoor trips never: a remembered crate in the yard is left alone")
    else
        assert(went and count(p,"eat")>=1 and #doorLog==2,"always: the same crate, the door shut behind it both ways")
    end
    C.stop(p)
    instanceof=instance
end
setting.trips="quiet"
print("PASS a remembered crate in the yard obeys the outdoor setting and the doors, as one just found")

-- A survivor upstairs fetches from a car on the ground floor: it comes back up, with the trunk and the door shut.
do
    carWorld(12,7)
    local vehicle,leaf,c=carWorld(12,7)
    local p=survivor(); p.square=World.square(1,1,1); p.values.HUNGER=.5
    local origin=p:getSquare()
    p.available={c}
    p.inventory.haveThisKeyId=function() return nil end
    Outdoors.forget(p); doorLog={}; carLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local went=false
    for _=1,100 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and p:getSquare()==origin then break end
    end
    T.tick(p)
    assert(went and count(p,"eat")>=1,"it went out to the car")
    assert(p:getSquare()==origin,"and is back on the floor it left: "..p:getSquare():getX()..","..p:getSquare():getY()..","..p:getSquare():getZ())
    assert(not leaf.open and carLog[#carLog]=="close","the trunk is shut")
    assert(not doorBetween(9,7,10,7):IsOpen(),"and so is the door")
    C.stop(p)
end
print("PASS upstairs, a car on the ground floor: out, back up, trunk and door shut")

-- The shop next door has a loft and its own front door: the survivor eats up there, comes back, and shuts both doors.
do
    newYard()
    World.yard(10,0,14,9,0)
    World.edge("door",14,7,15,7,0)
    local rec=World.record(15,4,5,5)
    World.room(rec,"shop",15,4,5,5,0); World.room(rec,"loft",15,4,5,5,1)
    World.stairs(17,8,0)
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    local upstairs=shelf(17,7,1)
    T.add(upstairs,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={upstairs}
    Options.searchBuildings=function() return true end
    Outdoors.forget(p); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local went=false
    for _=1,120 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and p:getSquare()==origin then break end
    end
    T.tick(p)
    Options.searchBuildings=nil
    assert(went and count(p,"eat")>=1,"it ate in the loft next door")
    assert(p:getSquare()==origin and p:getSquare():getZ()==0,"and is home on the floor it left")
    assert(not doorBetween(9,7,10,7):IsOpen() and not doorBetween(14,7,15,7):IsOpen(),"both its own door and the shop's are shut")
    assert(Outdoors.settle(p)==0,"nothing left on the ledger")
    C.stop(p)
end
print("PASS a trip to the loft next door comes home and shuts the doors of both buildings")

-- A car at 25 tiles with the vehicle distance at 30: the walk is longer than twice the radius and is not cut short.
do
    local vehicle,leaf,c=carWorld(35,7)
    World.yard(10,0,45,9,0)
    Options.vehicleDistance=function() return 30 end
    local p=survivor(); p.values.HUNGER=.5
    assert(carTrip(p,c,300),"a car 27 tiles from the door is fetched when the vehicle distance is 30")
    assert(count(p,"eat")>=1 and p:getSquare():getX()==7,"and the survivor is home")
    Options.vehicleDistance=nil
    C.stop(p)
end
print("PASS a car beyond the radius is not cut short by the route limit")

-- Danger on the way back in: a zombie far off in view does not park the walk in the yard, trunk open.
do
    local vehicle,leaf,c=carWorld(12,7)
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    p.available={c}
    p.inventory.haveThisKeyId=function() return nil end
    Outdoors.forget(p); doorLog={}; carLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local state=C.stateFor(p)
    local went,seen=false,false
    for _=1,120 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and count(p,"eat")>=1 and not seen then
            seen=true
            p.zombies=1; zombie(60,7)       -- in view, far away: not near the door, not after it
        end
        if seen and p:getSquare()==origin and not state.excursion then break end
    end
    assert(seen and p:getSquare()==origin,"it came in with a zombie in view: "..p:getSquare():getX()..","..p:getSquare():getY())
    assert(not leaf.open and not doorBetween(9,7,10,7):IsOpen(),"trunk and door shut behind it")
    assert(not state.shelter,"nothing followed: no room to hide in")
    C.stop(p)
end
print("PASS a zombie in view does not park the walk home in the yard")

-- Stop in the middle, at the car, outside: the survivor stays where it is (nothing carries it home), the ledger is kept
-- with the survivor and sent to the server, and when it is back inside the next job shuts the door that was left open
-- without going out, whatever Outdoor trips says.
do
    local vehicle,leaf,c=carWorld(12,7)
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    p.available={c}
    p.inventory.haveThisKeyId=function() return nil end
    local sent=0
    function p:transmitModData() sent=sent+1 end
    -- The ledger's file is keyed by world and character (Core/Data/Owner): a single player save with a settled identity.
    local modData={SecondNature={world="9"}}
    ModData={getOrCreate=function(name) modData[name]=modData[name] or {} return modData[name] end}
    function getServerOptions() return {getOptionByName=function() return nil end} end
    local meta=getWorld()
    function getWorld() return {getMetaGrid=function() return meta:getMetaGrid() end, getWorld=function() return "Save" end} end
    function p:getDescriptor() return {getForename=function() return "Ann" end, getSurname=function() return "Doe" end} end
    local files={}
    getFileWriter=function(name) local buf={} return {write=function(_,t) buf[#buf+1]=t end, close=function() files[name]=table.concat(buf) end} end
    getFileReader=function(name)
        local text=files[name]; if not text then return nil end
        local lines={}; for l in text:gmatch("[^\n]+") do lines[#lines+1]=l end
        local i=0
        return {readLine=function() i=i+1; return lines[i] end, close=function() end}
    end
    Outdoors.forget(p,true); doorLog={}; carLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    for _=1,60 do T.tick(p); if carLog[1]=="open" then break end end
    assert(leaf.open,"the trunk is open")
    local at=p:getSquare()
    C.stop(p); Q.clear(p)
    assert(p:getSquare()==at and at:getX()>=10,"Stop leaves the survivor where it is, outside")
    local ledger=Outdoors.ledger(p)
    assert(ledger and #ledger.cars==1 and #ledger.doors==1,"the car and the front door are on the ledger")
    assert(p.data.SecondNatureOpened==nil,"nothing was put in the survivor's own data")
    local Owner,Store=require "SecondNature/Core/Data/Owner",require "SecondNature/Core/Data/Store"
    local stored=Store.load("autopilot/"..Owner.world().."/"..Owner.character(p).."/opened")
    assert(stored and stored.cars[1].script=="Base.CarNormal","the ledger is in a file of its own")
    Outdoors.reloadLedger(p)
    assert(#Outdoors.ledger(p).cars==1 and #Outdoors.ledger(p).doors==1,"read back from it, as a new session does")
    ledger=Outdoors.ledger(p)
    local sentBefore=sent
    Outdoors.noteDoor(p,{x=1,y=1,z=0},{x=2,y=1,z=0},{x=1,y=1,z=0})
    Outdoors.dropDoor(p,"1:1|2:1|0")
    assert(sent==sentBefore,"recording and dropping a door sends the survivor's data nowhere")
    assert(ledger.cars[1].script=="Base.CarNormal" and ledger.cars[1].x==12,"the car is kept by its script and place, not the game's runtime number")
    -- Back inside by the player's hand, the front door left open behind.
    local door=doorBetween(9,7,10,7); door.open=true; p.square=origin
    Outdoors.forget(p)
    setting.trips="never"
    begin(p,true)
    local farthest=0
    for _=1,60 do
        T.tick(p)
        farthest=math.max(farthest,p:getSquare():getX())
        if not door:IsOpen() and p:getSquare()==origin then break end
    end
    assert(not door:IsOpen(),"the door left open is shut")
    assert(farthest<=9,"without stepping outside, with outdoor trips never: "..farthest)
    assert(p:getSquare()==origin,"and the survivor is where it was, indoors")
    assert(leaf.open and #Outdoors.ledger(p).cars==1,"the car is not gone after: it waits for a trip that passes")
    -- It does not go round again.
    local walks=count(p,"ISWalkToTimedAction")
    for _=1,120 do T.tick(p) end
    assert(count(p,"ISWalkToTimedAction")==walks and not door:IsOpen(),"once is enough: no walking in and out every half minute")
    assert(#Outdoors.ledger(p).doors==0,"the door is off the ledger")
    T.client=false; setting.trips="quiet"
    getFileWriter,getFileReader=nil,nil
    C.stop(p)
end
print("PASS Stop at the car: the survivor stays, the ledger is kept in a file, and the next job shuts the door from inside, once")

-- The door the pathfinder opened a step ahead of the crossing is on the ledger when Stop comes between: here the
-- shop's door, which nothing had recorded when the trip was planned.
do
    newYard()
    World.edge("door",14,7,15,7,0)
    local rec=World.record(15,4,5,5)
    World.room(rec,"shop",15,4,5,5,0)
    local p=survivor(); p.values.HUNGER=.5
    local shelfNext=shelf(17,7,0)
    T.add(shelfNext,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={shelfNext}
    Options.searchBuildings=function() return true end
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local door=doorBetween(14,7,15,7)
    p.haltAtDoor=14
    for _=1,60 do T.tick(p); if door:IsOpen() then break end end
    Options.searchBuildings=nil
    assert(door:IsOpen() and p:getSquare():getX()==14,"opened, and the survivor has not crossed")
    local ledger=Outdoors.ledger(p)
    for _,entry in ipairs(ledger.doors) do assert(entry.ax~=14,"not yet seen: it was opened between two looks") end
    C.stop(p)
    local found
    for _,entry in ipairs(Outdoors.ledger(p).doors) do if entry.ax==14 and entry.bx==15 then found=true end end
    assert(found,"Stop looks once more before the trip is dropped: the shop's door is on the ledger")
end
print("PASS a Stop between the pathfinder opening a door and the crossing does not lose the door")

-- The front door open already when the trip begins: it is shut on the way out and again on the way back.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    local door=doorBetween(9,7,10,7); door.open=true
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local went=false
    for _=1,100 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and p:getSquare()==origin then break end
    end
    T.tick(p); T.tick(p)
    assert(went and count(p,"eat")>=1,"it fetched the food")
    assert(not door:IsOpen() and #doorLog==2,"an open front door is shut going out and again coming back: "..#doorLog)
    assert(#Outdoors.ledger(p).doors==0,"nothing left on the ledger")
    C.stop(p)
end
print("PASS a front door already open is crossed, shut behind and shut again coming back")

-- The zombie is at the door but out of sight of the resting spot: the check is where the survivor comes in, not
-- only where it ends up.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5; p.hungerMoodle=3
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p); doorLog={}
    begin(p,false)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local state=C.stateFor(p)
    local went,placed=false,false
    for _=1,120 do
        T.tick(p)
        Recovery.setAway(p,state,false)
        if p:getSquare():getX()>=10 then went=true end
        if went and #doorLog==2 and not placed then
            placed=true; p.zombies=1; zombie(14,7)       -- 5 tiles from the door, 7 from the resting spot
        end
        if state.shelter then break end
    end
    assert(state.shelter,"it noticed at the door")
    assert(p:getSquare():getX()<=9,"and it is inside, not leading it on home")
    C.stop(p)
end
print("PASS followed: the check is made at the door it came in by")

-- The key is gone from the inventory by the time the car's door is reached: the open action is not run (the game
-- would sound the alarm on completing it, a locked door or not), and the survivor goes home without the job stopping.
do
    local vehicle,leaf,c=carWorld(12,7)
    leaf.locked=true
    function vehicle:isAlarmed() return true end
    function vehicle:isPreviouslyEntered() return false end
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    local held=1234
    p.available={c}
    p.inventory.haveThisKeyId=function(_,id) return held==id and {} or nil end
    p.onDoorShut=function() held=nil end            -- it drops out of the pack as the building's door shuts behind
    Outdoors.forget(p); doorLog={}; carLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local went=false
    for _=1,80 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and p:getSquare()==origin then break end
    end
    for _=1,3 do T.tick(p) end
    assert(went,"it set out with the key")
    assert(#carLog==0,"no unlock, no open, so no alarm: "..table.concat(carLog,","))
    assert(leaf.locked and not leaf.open,"the car is as it was")
    assert(C.status(p).active and p:getSquare()==origin,"the job goes on and the survivor is home")
    C.stop(p)
end
print("PASS a key that is gone by the car's door stops the open action before the game can sound the alarm")

-- ======================================================================= second round
-- A door of the next building left open on the ledger, outdoor trips never: the cleanup does not go out for it, and
-- does not leave the survivor's own door open either.
do
    newYard()
    World.edge("door",14,7,15,7,0)
    local rec=World.record(15,4,5,5)
    World.room(rec,"shop",15,4,5,5,0)
    local p=survivor(); p.values.HUNGER=0
    local origin=p:getSquare()
    local shop=doorBetween(14,7,15,7); shop.open=true
    Outdoors.noteDoor(p,{x=14,y=7,z=0},{x=15,y=7,z=0},{x=7,y=7,z=0})
    local front=doorBetween(9,7,10,7); front.open=true
    Outdoors.noteDoor(p,{x=9,y=7,z=0},{x=10,y=7,z=0},{x=7,y=7,z=0})
    Outdoors.forget(p,true)
    setting.trips="never"
    begin(p,true)
    local farthest=0
    for _=1,100 do
        T.tick(p)
        farthest=math.max(farthest,p:getSquare():getX())
    end
    assert(farthest<=9,"it did not go out to the shop's door: "..farthest)
    assert(not front.open and shop.open,"its own door is shut from inside; the shop's waits for a trip that passes")
    assert(p:getSquare()==origin,"and it is where it was, indoors")
    setting.trips="quiet"
    C.stop(p)
end
print("PASS cleanup does not go out for another building's door with outdoor trips never")

-- Remembered stop outside against an unopened cupboard indoors: the cupboard first, at ordinary hunger.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.4; p.hungerMoodle=2
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    local cupboard=shelf(6,1,0,false)
    p.available={crate,cupboard}
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    local state=C.stateFor(p)
    state.hints=state.hints or {}
    local instance=instanceof
    function instanceof(item,kind) if kind=="IsoObject" then return item~=nil and item.kind=="IsoObject" end return instance(item,kind) end
    local object=crate.square.objects[#crate.square.objects]
    assert(Hints.remember(state.hints,{kind="food",object=object,square=crate.square,container=crate},T.now))
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local first
    for _=1,40 do
        T.tick(p)
        local trip=state.excursion
        if trip and trip.target and not first then first=trip.target end
        if first then break end
    end
    instanceof=instance
    assert(first and first.container==cupboard and not first.outdoor,"the unopened cupboard before the remembered crate outside")
    C.stop(p)
end
print("PASS a remembered stop outside does not jump the building's unopened cupboards")

-- Chased on the way in while away: it goes on in and shuts the door behind it; it does not stand in the yard.
do
    local vehicle,leaf,c=carWorld(12,7)
    local p=survivor(); p.values.HUNGER=.5
    p.available={c}
    p.inventory.haveThisKeyId=function() return nil end
    Outdoors.forget(p,true); doorLog={}; carLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local state=C.stateFor(p)
    local went,chased=false,false
    for _=1,160 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and count(p,"eat")>=1 and not chased then chased=true; p.chasing=1; p.zombies=1; zombie(p:getSquare():getX()+2,7) end
        if chased and not state.excursion and p:getSquare():getX()<=9 and not doorBetween(9,7,10,7):IsOpen() then break end
    end
    assert(chased and p:getSquare():getX()<=9,"chased in the yard, away: it got inside ("..p:getSquare():getX()..")")
    assert(not doorBetween(9,7,10,7):IsOpen() and not leaf.open,"the door and the trunk shut behind it")
    C.stop(p)
end
print("PASS chased outdoors while away: in, and the door shut, not stranded in the yard")

-- A way in with no door: the check is made at the first step inside.
do
    newYard()
    World.edge("open",9,7,10,7,0)
    local p=survivor(); p.values.HUNGER=.5; p.hungerMoodle=3
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local state=C.stateFor(p)
    local went,placed=false,false
    for _=1,120 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and count(p,"eat")>=1 and not placed then placed=true; p.zombies=1; zombie(14,7); p.pauseAt=9 end   -- 5 tiles from the opening, 7 from the resting spot
        if state.shelter then break end
    end
    assert(state.shelter and #doorLog==0,"a gap in the wall has no door to shut, and it was noticed all the same")
    assert(p:getSquare():getX()<=9,"as it came in")
    C.stop(p)
end
print("PASS a way in with no door is checked at the first step inside")

-- Loan returns do not wait out the shelter hold.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5; p.hungerMoodle=3
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p,true); doorLog={}
    begin(p,false)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local state=C.stateFor(p)
    local went,placed=false,false
    for _=1,120 do
        T.tick(p)
        Recovery.setAway(p,state,false)
        if p:getSquare():getX()>=10 then went=true end
        if went and #doorLog==2 and not placed then placed=true; p.zombies=1; zombie(14,7) end
        if state.shelter then break end
    end
    assert(state.shelter,"sheltering")
    local Supplies=require "SecondNature/Autopilot/Supplies"
    local bag=T.container()
    bag.root=p.inventory
    bag.containingItem=T.add(p.inventory,T.item("InventoryContainer",{inventory=bag}))
    local book=T.add(bag,T.item("Literature"))
    local loan=assert(Supplies.loan(p,book))
    T.remove(bag,book)
    T.add(p.inventory,book)
    loan.defer=nil
    state.loans[#state.loans+1]=loan
    for _=1,10 do T.tick(p) end
    assert(bag:contains(book) and state.shelter,"a borrowed thing is taken back while it keeps still in the room")
    C.stop(p)
end
print("PASS loan returns do not wait out the shelter hold")

-- No false farewell: starting Autopilot with the only food in the yard does not call it "no food it could use".
do
    newYard()
    local p=survivor(); p.values.HUNGER=.3
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p,true)
    begin(p,true)
    for _=1,6 do T.tick(p) end                    -- seconds in: nothing has had time to be quiet
    local seen
    for _,issue in ipairs(C.outlook(p).issues) do if issue.id=="food" then seen=issue end end
    assert(not seen or not seen.text:find("No food it could use",1,true),"the crate counts as food it would fetch: "..tostring(seen and seen.text))
    for _,alert in ipairs(p.alerts) do assert(not alert.detail:find("No food it could use",1,true),alert.detail) end
    C.stop(p)
end
print("PASS a survivor leaving with food in the yard is not told it has none")

-- ======================================================================= third round
-- The car's access square is the outdoor tile of the front door: arrival at the door is on the home-side tile only. On
-- the far tile of a door that is shut the way home goes through it first, and shuts it from inside.
do
    local vehicle,leaf,c=carWorld(12,7)
    local area=World.square(10,7,0); vehicle.area=area; c.square=area
    function area:getVehicleContainer() return vehicle end
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    carTrip(p,c,185,nil,100)
    for _=1,4 do T.tick(p) end
    local front=doorBetween(9,7,10,7)
    assert(count(p,"eat")>=1 and p:getSquare()==origin,"it fetched from the trunk at the door and is home")
    assert(not front:IsOpen(),"the front door is shut behind it on the way in")
    assert(#doorLog==2 and doorLog[1].x==10 and doorLog[2].x==9,"shut from outside going out and from inside coming back: "..#doorLog)
    assert(#Outdoors.ledger(p).doors==0 and not leaf.open,"nothing left on the ledger, the trunk shut")
    C.stop(p)
end
print("PASS a car at the front door: the way home goes through the door and shuts it from inside")

-- A chase met on the first step into the next building, on the way out: the way home carries on (the survivor's own
-- building is not the shop), the shop's door is not left open, no room is hidden in over there.
do
    newYard()
    World.edge("door",14,7,15,7,0)
    local rec=World.record(15,4,5,5)
    World.room(rec,"shop",15,4,5,5,0)
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    local shelfNext=shelf(17,7,0)
    T.add(shelfNext,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={shelfNext}
    Options.searchBuildings=function() return true end
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local state=C.stateFor(p)
    local chased=false
    p.pauseAt=15                                   -- one look at the world from the first tile inside the shop
    for _=1,200 do
        T.tick(p)
        if p:getSquare():getX()==15 and not chased then chased=true; p.chasing=1; p.zombies=1; zombie(16,7) end
        if chased and p:getSquare():getX()<=9 and not state.excursion and not state.parkedTrip then break end
    end
    Options.searchBuildings=nil
    assert(chased,"it was in the shop's doorway when the chase began")
    assert(p:getSquare():getX()<=9,"and went home, not on: "..p:getSquare():getX())
    assert(not doorBetween(14,7,15,7):IsOpen() and not doorBetween(9,7,10,7):IsOpen(),"both doors shut behind it")
    assert(not state.shelter or state.shelter.origin,"no room over there was hidden in")
    C.stop(p)
end
print("PASS chased in the next building on the way out: home, both doors shut")

-- Dying of hunger, a zombie in view before the walk out ran: the trip is not taken.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.8; p.hungerMoodle=4
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    local state=C.stateFor(p)
    local exposed=false
    local farthest=0
    for _=1,60 do
        T.tick(p)
        farthest=math.max(farthest,p:getSquare():getX())
        if not exposed and state.excursion and state.excursion.stage=="outbound" then
            exposed=true; p.zombies=1; zombie(18,7)       -- in view, 11 tiles off, after the trip was planned
        end
    end
    assert(exposed,"the trip was planned")
    -- (The walk double carries the survivor to the tile outside the door in the tick it was queued; the real walk would not
    -- have got that far.) It does not go on to the crate, eat in the yard, or stay out.
    assert(farthest<=10 and count(p,"eat")==0,"with a zombie in view it did not go on for the crate ("..farthest..")")
    assert(p:getSquare():getX()<=9 and not doorBetween(9,7,10,7):IsOpen(),"it is back inside with the door shut")
    C.stop(p)
end
print("PASS dying of hunger: a zombie in view before the walk out ran turns the yard trip back")

-- The same with the zombie close but not in view (heard, so nothing guards): each step of the way out asks again.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.8; p.hungerMoodle=4
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    local state=C.stateFor(p)
    local exposed,farthest=false,0
    for _=1,60 do
        T.tick(p)
        farthest=math.max(farthest,p:getSquare():getX())
        if not exposed and state.excursion and state.excursion.stage=="outbound" then exposed=true; zombie(11,7) end   -- four tiles off, not seen
    end
    assert(exposed and count(p,"eat")==0,"a zombie close but unseen turned the dying survivor back before the crate")
    assert(farthest<=9,"and the queued walk out was dropped before it crossed the door: "..farthest)
    assert(p:getSquare():getX()<=9 and not doorBetween(9,7,10,7):IsOpen(),"back inside, door shut")
    C.stop(p)
end
print("PASS dying of hunger: each step of the way out asks the gate again")

-- Dying of hunger: known food indoors beats a remembered crate in the yard.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.8; p.hungerMoodle=4
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    local pantry=shelf(6,1,0)
    T.add(pantry,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate,pantry}
    Outdoors.forget(p,true)
    begin(p,true)
    local state=C.stateFor(p)
    state.hints=state.hints or {}
    local instance=instanceof
    function instanceof(item,kind) if kind=="IsoObject" then return item~=nil and item.kind=="IsoObject" end return instance(item,kind) end
    assert(Hints.remember(state.hints,{kind="food",object=crate.square.objects[#crate.square.objects],square=crate.square,container=crate},T.now))
    local first
    for _=1,40 do
        T.tick(p)
        local trip=state.excursion
        if trip and trip.target and not first then first=trip.target end
        if first then break end
    end
    instanceof=instance
    assert(first and first.container==pantry and not first.outdoor,"known food in the pantry before the remembered crate, though it is dying")
    C.stop(p)
end
print("PASS dying of hunger: known indoor food before a remembered crate outside")

-- A door left open on the ledger, cleanup begun: the player takes over, and the record and the survivor's place are left
-- as they are; the walk is not picked up again as if nothing had happened.
do
    newYard()
    local p=survivor(); p.values.HUNGER=0
    local origin=p:getSquare()
    local front=doorBetween(9,7,10,7); front.open=true
    Outdoors.noteDoor(p,{x=9,y=7,z=0},{x=10,y=7,z=0},{x=7,y=7,z=0})
    Outdoors.forget(p,true)
    setting.trips="never"
    begin(p,true)
    local state=C.stateFor(p)
    for _=1,60 do T.tick(p); if state.closing then break end end
    assert(state.closing,"the cleanup began")
    p.square=World.square(2,2,0)                      -- the player carries the survivor off
    state.walkTakenOver=true
    T.tick(p)
    assert(state.closing==nil,"a takeover ends the cleanup")
    assert(#Outdoors.ledger(p).doors==1 and front.open,"the door is still open and still on the ledger")
    assert(p:getSquare():getX()==2,"and the survivor is not walked back to where the cleanup began")
    setting.trips="quiet"
    C.stop(p)
end
print("PASS a takeover ends the cleanup and keeps its record")

-- The walk for a cleanup is blocked: the door stays on the ledger, and is shut when the way is clear.
do
    newYard()
    local p=survivor(); p.values.HUNGER=0
    p.square=World.square(7,6,0)                      -- not beside the door: it has to walk
    local front=doorBetween(9,7,10,7); front.open=true
    Outdoors.noteDoor(p,{x=9,y=7,z=0},{x=10,y=7,z=0},{x=7,y=7,z=0})
    Outdoors.forget(p,true)
    setting.trips="never"
    p.pathBlocked=true
    begin(p,true)
    local state=C.stateFor(p)
    for _=1,80 do T.tick(p) end
    assert(front.open and #Outdoors.ledger(p).doors==1,"the walk was blocked: the door is open and its record kept")
    p.pathBlocked=nil
    T.now=T.now+130000
    for _=1,80 do T.tick(p); if not front.open and #Outdoors.ledger(p).doors==0 then break end end
    assert(not front.open and #Outdoors.ledger(p).doors==0,"later, with the way clear, it is shut and the record goes")
    setting.trips="quiet"
    C.stop(p)
end
print("PASS a blocked cleanup walk keeps the record and tries again later")

-- An old record of the shop's door open: a normal yard trip does not detour to it on the way home.
do
    newYard()
    World.edge("door",14,7,15,7,0)
    local rec=World.record(15,4,5,5)
    World.room(rec,"shop",15,4,5,5,0)
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    local crate=shelf(11,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    local shop=doorBetween(14,7,15,7); shop.open=true
    Outdoors.noteDoor(p,{x=14,y=7,z=0},{x=15,y=7,z=0},{x=7,y=7,z=0},"an earlier trip")
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local farthest,went=0,false
    for _=1,100 do
        T.tick(p)
        farthest=math.max(farthest,p:getSquare():getX())
        if p:getSquare():getX()>=10 then went=true end
        if went and p:getSquare()==origin then break end
    end
    assert(went and count(p,"eat")>=1 and p:getSquare()==origin,"it fetched and came home")
    assert(farthest<=11,"without going on to the shop's door: "..farthest)
    assert(shop.open,"the shop's door waits for a trip that passes it")
    C.stop(p)
end
print("PASS an old open door off the trip's path is not gone back to")

-- Parked while still indoors on the way out: nothing followed it in, so no alert, no hold, no pause.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p,true)
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local state=C.stateFor(p)
    local exposed=false
    for _=1,40 do
        T.tick(p)
        if not exposed and state.excursion and p:getSquare():getX()<=9 then
            exposed=true; p.zombies=1; zombie(11,7)       -- in view, four tiles off the survivor, outside
        end
    end
    assert(exposed,"the trip was planned with the survivor indoors")
    assert(not state.shelter,"nothing followed it in: it was never out")
    for _,alert in ipairs(p.alerts) do assert(not alert.detail:find("followed",1,true),alert.detail) end
    assert(not Outdoors.paused(p,T.now),"and outdoor trips are not paused for twenty minutes")
    C.stop(p)
end
print("PASS no 'followed back in' while the survivor is still indoors on the way out")

-- Stop outside: the survivor is stood up if Second Nature crouched it.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p,true)
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    for _=1,60 do T.tick(p); if p:getSquare():getX()>=10 then break end end
    assert(p:getSquare():getX()>=10 and p.sneaking,"outside, crouched")
    C.stop(p); Q.clear(p)
    assert(not p.sneaking,"Stop stands it up again")
end
print("PASS Stop outside stands the survivor up")

-- A car in the survivor's own garage, outdoor trips never: the trunk is shut again too.
do
    newYard()
    local vehicle,leaf,c=newCar(2,5)
    local center,area=vehicle.center,vehicle.area
    center.def=World.square(2,5,0).def
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    setting.trips="never"
    p.available={c}
    p.inventory.haveThisKeyId=function() return nil end
    Outdoors.forget(p,true); doorLog={}; carLog={}
    begin(p,true)
    for _=1,80 do T.tick(p); if count(p,"eat")>=1 and p:getSquare()==origin then break end end
    for _=1,6 do T.tick(p) end
    setting.trips="quiet"
    assert(carLog[1]=="open","the trunk was opened from beside the car: "..table.concat(carLog,","))
    assert(carLog[#carLog]=="close" and not leaf.open,"and shut again: "..table.concat(carLog,","))
    assert(#Outdoors.ledger(p).cars==0,"nothing left on the ledger")
    C.stop(p)
end
print("PASS a trunk opened in the survivor's own garage is shut again")

-- A zombie only seen through a window does not stop ordinary scouting of known indoor food.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5; p.hungerMoodle=3
    local pantry=shelf(6,1,0)
    T.add(pantry,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={pantry}
    Outdoors.forget(p,true)
    begin(p,true)
    p.zombies=1; zombie(18,7)                          -- in the street, eleven tiles off, in view
    local state=C.stateFor(p)
    local Recovery=require "SecondNature/Autopilot/Recovery"
    for _=1,80 do T.tick(p); if count(p,"eat")>=1 then break end end
    assert(count(p,"ISWalkToTimedAction")>=1 and count(p,"eat")>=1,"it walked to the pantry and ate, with a zombie in view outside")
    assert(Recovery.readGuard(p,state)=="wary" and state.guard.window==true,"a zombie in the street is a guard that scouting and the forecast look past")
    zombies[1].x=6; zombies[1].y=6; T.frame()           -- in the house with it, a frame later
    assert(Recovery.readGuard(p,state)=="wary" and not state.guard.window,"one in the building is a guard for everything")
    C.stop(p)
end
print("PASS a zombie seen only from inside does not stop scouting known indoor food")

-- A remembered stop in another building carries the building distance, not the radius.
do
    newYard()
    World.edge("door",14,7,15,7,0)
    local rec=World.record(15,4,5,5)
    World.room(rec,"shop",15,4,5,5,0)
    local p=survivor(); p.values.HUNGER=.5; p.hungerMoodle=2
    local shopShelf=shelf(17,7,0)
    T.add(shopShelf,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={shopShelf}
    Options.searchBuildings=function() return true end
    Outdoors.forget(p,true)
    begin(p,true)
    local state=C.stateFor(p)
    state.hints=state.hints or {}
    local instance=instanceof
    function instanceof(item,kind) if kind=="IsoObject" then return item~=nil and item.kind=="IsoObject" end return instance(item,kind) end
    assert(Hints.remember(state.hints,{kind="food",object=shopShelf.square.objects[#shopShelf.square.objects],square=shopShelf.square,container=shopShelf},T.now))
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local trip
    for _=1,40 do T.tick(p); trip=state.excursion; if trip and trip.target then break end end
    instanceof=instance
    Options.searchBuildings=nil
    assert(trip and trip.target and trip.target.remembered,"it set out for the remembered stop")
    assert(trip.reachBound=="building" and trip.routeLimit==2*Outdoors.settings().buildingDistance,
        "held to the building distance: "..tostring(trip.reachBound)..","..tostring(trip.routeLimit))
    C.stop(p)
end
print("PASS a remembered stop in another building is held to the building distance")

-- ======================================================================= fourth round
-- Gaps in the walls instead of doors, on both entrances: a chase met on the first tile inside the next building still
-- takes the survivor home (the entry check is for its own building, not any building).
do
    newYard()
    World.edge("open",9,7,10,7,0)
    World.edge("open",14,7,15,7,0)
    local rec=World.record(15,4,5,5)
    World.room(rec,"shop",15,4,5,5,0)
    local p=survivor(); p.values.HUNGER=.5
    local shelfNext=shelf(17,7,0)
    T.add(shelfNext,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={shelfNext}
    Options.searchBuildings=function() return true end
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local state=C.stateFor(p)
    local chased=false
    p.pauseAt=15
    for _=1,200 do
        T.tick(p)
        if p:getSquare():getX()==15 and not chased then chased=true; p.chasing=1; p.zombies=1; zombie(16,7) end
        if chased and p:getSquare():getX()<=9 then break end
    end
    Options.searchBuildings=nil
    assert(chased and p:getSquare():getX()<=9,"it was in the shop's doorway and went home through the gaps, not stranded there: "..p:getSquare():getX())
    assert(not state.shelter or state.shelter.origin,"and did not hide in the shop")
    C.stop(p)
end
print("PASS gaps on both entrances: a chase in the next building's doorway still goes home")

-- The survivor starts on the inside tile of the front door: the way back ends there, and the door is shut before the
-- outing is over, not left to a cleanup.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5
    p.square=World.square(9,7,0)
    local origin=p:getSquare()
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local state=C.stateFor(p)
    local went,shutAtEnd=false,nil
    for _=1,120 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and p:getSquare()==origin and not state.excursion then shutAtEnd=not doorBetween(9,7,10,7):IsOpen(); break end
    end
    assert(went and count(p,"eat")>=1,"it fetched from the crate")
    assert(shutAtEnd==true,"the door is shut when the outing ends at the door's inside tile")
    assert(#doorLog==2 and #Outdoors.ledger(p).doors==0,"shut going out and coming back, nothing left on the ledger: "..#doorLog)
    C.stop(p)
end
print("PASS a return that ends on the door's inside tile shuts the door first")

-- A close that does not take (the game refuses to toggle an obstructed door) leaves the record, which is read from the
-- leaf; the next idle pass shuts it once the way is clear.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    local front=doorBetween(9,7,10,7)
    local toggle=front.ToggleDoor
    front.stuck=true
    function front:ToggleDoor(...) if self.stuck and self.open then return end return toggle(self,...) end
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local state=C.stateFor(p)
    local went=false
    for _=1,120 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and p:getSquare()==origin and not state.excursion then break end
    end
    assert(front.open and #Outdoors.ledger(p).doors==1,"the close did not take: the door is open and its record is kept")
    front.stuck=nil
    T.now=T.now+60000
    for _=1,60 do T.tick(p); if not front.open and #Outdoors.ledger(p).doors==0 then break end end
    assert(not front.open and #Outdoors.ledger(p).doors==0,"later, with it free, it is shut and the record goes")
    C.stop(p)
end
print("PASS a close that did not take keeps its record")

-- The survivor's own front door is locked: it is still the way out, and is shut behind it both ways.
do
    newYard()
    World.edge("locked",9,7,10,7,0)
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    local crate=shelf(12,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p,true); doorLog={}
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local went=false
    for _=1,100 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and p:getSquare()==origin then break end
    end
    for _=1,3 do T.tick(p) end
    assert(went and count(p,"eat")>=1,"it went out by its locked door and fetched the crate")
    assert(#doorLog==2,"and shut it behind it both ways: "..#doorLog)
    C.stop(p)
end
print("PASS a locked front door is still the way out, and is shut behind the survivor")

-- An attended chase beside the car parks the trip: the survivor stays crouched where it is.
do
    local vehicle,leaf,c=carWorld(12,7)
    local p=survivor(); p.values.HUNGER=.5; p.hungerMoodle=3
    p.available={c}
    p.inventory.haveThisKeyId=function() return nil end
    Outdoors.forget(p,true); doorLog={}; carLog={}
    begin(p,false)
    local state=C.stateFor(p)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local chased,parked,stood=false,false,false
    for _=1,120 do
        T.tick(p)
        Recovery.setAway(p,state,false)
        if p:getSquare():getX()>=12 and count(p,"eat")>=1 and not chased then chased=true; p.chasing=1; p.zombies=1; zombie(p:getSquare():getX()+2,7) end
        if chased and state.parkedTrip then parked=true; if not p.sneaking then stood=true end end
        if parked and not stood then
            -- a few more looks while it waits
            for _=1,3 do T.tick(p); Recovery.setAway(p,state,false); if not p.sneaking then stood=true end end
            break
        end
    end
    assert(chased and parked,"the chase parked the trip")
    assert(not stood,"and the survivor was not stood up in the open")
    C.stop(p)
end
print("PASS an attended chase does not stand a parked survivor up")

-- A zombie only seen from inside is a guard that everything but scouting still obeys.
do
    newYard()
    local p=survivor(); p.values.HUNGER=.2
    Outdoors.forget(p,true)
    begin(p,true)
    p.zombies=1; zombie(18,7)
    local Presence=SecondNatureTest.presence
    local state=C.stateFor(p)
    T.tick(p)
    local Recov=require "SecondNature/Autopilot/Recovery"
    Recov.readGuard(p,state)
    assert(state.guard and state.guard.level=="wary" and state.guard.window,"the guard is there, marked as seen from inside")
    assert(not Recov.permit(p,state,"explore",T.now),"idle work and practice are held back by it as before")
    C.stop(p)
end
print("PASS a zombie seen only from inside still guards what is not scouting")

-- A remembered stop in the shop: set the nearby-building distance below the shop's door and it is not walked to.
do
    newYard()
    World.edge("door",14,7,15,7,0)
    local rec=World.record(15,4,5,5)
    World.room(rec,"shop",15,4,5,5,0)
    local p=survivor(); p.values.HUNGER=.5; p.hungerMoodle=2
    local shopShelf=shelf(17,7,0)
    T.add(shopShelf,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={shopShelf}
    Options.searchBuildings=function() return true end
    Options.buildingDistance=function() return 3 end         -- the shop's door is four tiles from ours
    Outdoors.forget(p,true)
    begin(p,true)
    local state=C.stateFor(p)
    state.hints=state.hints or {}
    local instance=instanceof
    function instanceof(item,kind) if kind=="IsoObject" then return item~=nil and item.kind=="IsoObject" end return instance(item,kind) end
    assert(Hints.remember(state.hints,{kind="food",object=shopShelf.square.objects[#shopShelf.square.objects],square=shopShelf.square,container=shopShelf},T.now))
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local farthest=0
    for _=1,40 do T.tick(p); farthest=math.max(farthest,p:getSquare():getX()) end
    instanceof=instance
    Options.searchBuildings=nil; Options.buildingDistance=nil
    assert(farthest<=9 and count(p,"eat")==0,"the shop no longer qualifies at three tiles: it was not walked to ("..farthest..")")
    C.stop(p)
end
print("PASS a remembered stop in a building that no longer qualifies is not walked to")

-- A car of an old record, open, nine tiles from the way home: a trip that passes does not shut it from there.
do
    local vehicle,leaf,c=carWorld(20,7)
    leaf.open=true
    local p=survivor(); p.values.HUNGER=.5
    local origin=p:getSquare()
    local crate=shelf(11,7,0)
    T.add(crate,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
    p.available={crate}
    Outdoors.forget(p,true); doorLog={}; carLog={}
    Outdoors.noteCar(p,vehicle,vehicle.doorPart)
    begin(p,true)
    Danger.quietFor(Body.of(p),T.now); quiet(p,200)
    local went=false
    for _=1,100 do
        T.tick(p)
        if p:getSquare():getX()>=10 then went=true end
        if went and p:getSquare()==origin and not C.stateFor(p).excursion then break end
    end
    assert(went and count(p,"eat")>=1,"it fetched from the crate")
    assert(leaf.open and #carLog==0,"the car nine tiles off was not shut from here: "..table.concat(carLog,","))
    C.stop(p)
end
print("PASS a car far from the trip's way is not shut from a distance")

-- ======================================================================= fifth round
-- A zombie seen only through a window: at every hunger level, away or present, the walk to the pantry still goes ahead
-- (levels 0 to 2 ask Recovery.permit, which used to refuse under any guard).
for _,away in ipairs({true,false}) do
    for level=(away and 0 or 1),2 do          -- (present at level 0 does not set out even with nothing in view)
        for _,zombieSeen in ipairs({false,true}) do
            newYard()
            local p=survivor(); p.values.HUNGER=.2+.1*level; p.hungerMoodle=level
            local pantry=shelf(6,1,0)
            T.add(pantry,T.item("Food",{hunger=-.9,baseHunger=-.9,calories=600}))
            p.available={pantry}
            Outdoors.forget(p,true)
            begin(p,away)
            local state=C.stateFor(p)
            if zombieSeen then p.zombies=1; zombie(18,7) end
            for _=1,120 do
                T.tick(p)
                if not away then Recovery.setAway(p,state,false) end
                if count(p,"eat")>=1 then break end
            end
            local label="level "..level..(away and " away" or " present")..(zombieSeen and " with a zombie in the street" or " (control)")
            assert(count(p,"eat")>=1,"it walked to the pantry and ate: "..label)
            C.stop(p)
        end
    end
end
print("PASS a zombie seen only through a window does not hold back the walk to known food at any hunger level")

-- A zombie seen only through a window: the walk to an unopened cupboard goes ahead too (not only to known food).
for _,level in ipairs({0,1,2}) do
    for _,zombieSeen in ipairs({false,true}) do
        newYard()
        local p=survivor(); p.values.HUNGER=.2+.1*level; p.hungerMoodle=level
        local cupboard=shelf(6,1,0,false)          -- never opened: its contents are not known
        p.available={cupboard}
        Outdoors.forget(p,true)
        begin(p,true)
        local state=C.stateFor(p)
        if zombieSeen then p.zombies=1; zombie(18,7) end
        local target
        for _=1,60 do
            T.tick(p)
            local trip=state.excursion
            if trip and trip.target and trip.target.container==cupboard then target=trip.target; break end
        end
        local label="level "..level..(zombieSeen and " with a zombie in the street" or " (control)")
        assert(target and target.unknown,"it set out for the unopened cupboard: "..label)
        C.stop(p)
    end
end
print("PASS a zombie seen only through a window does not stop the walk to an unopened cupboard")

-- An explicit plan held for a missing item may look in an unreplicated MP container. The
-- contract's loot pane makes the contents visible only when refreshed from genuine reach.
do
    local G = loadTest and loadTest("autopilot/chores_game.lua") or assert(loadfile("tests/autopilot/chores_game.lua"))()
    Perks.Tailoring = {name="Tailoring",getName=function() return "Tailoring" end,
        getXpForLevel=function() return 100 end,getTotalXpForLevel=function(_,level) return level*100 end}
    local searchNearby,serverOptions=Options.searchNearby,getServerOptions
    function getServerOptions() return {getBoolean=function() return false end} end
    T.client=true
    for _, mode in ipairs({"scouting-off","known","unknown"}) do
        newYard()
        local p=survivor()
        local origin=p:getSquare()
        local crate=shelf(6,1,0,mode=="known")
        local garment=G.clothing(T,{covered={0}})
        if crate.explored then T.add(crate,garment) end
        p.available={crate}
        local refresh=p.lootPage.refreshBackpacks
        local requested=false
        p.lootPage.refreshBackpacks=function()
            if not crate.explored and p:getSquare():canReachTo(crate.square) then
                crate.explored,requested=true,true
                T.add(crate,garment)
            end
            refresh()
        end
        Options.searchNearby=function() return mode~="scouting-off" end
        assert(C.start(p,"plan",false,"tailoring"))
        local state=C.stateFor(p)
        Recovery.setAway(p,state,true)
        local chose
        for _=1,45 do
            T.tick(p)
            local trip=state.excursion
            if trip and trip.kind=="garment" and trip.target.container==crate then chose=trip.target end
            if garment:getContainer()==p:getInventory() then break end
        end
        if mode=="scouting-off" then
            assert(not requested and not chose and p:getSquare()==origin,"scouting off cannot search for a plan's supplies")
        else
            assert(chose and (chose.unknown==true)==(mode=="unknown"),mode..": the plan chose the shelf, not its unobserved contents")
            assert(requested==(mode=="unknown") and garment:getContainer()==p:getInventory(),
                mode..": the garment arrived through the ordinary loan/transfer only after reaching the shelf")
        end
        C.stop(p)
    end
    T.client,Options.searchNearby,getServerOptions=false,searchNearby,serverOptions
    Perks.Tailoring=nil
end
print("PASS an explicit MP plan fetches real stock revealed by a permitted adjacent look, not while scouting is off")

-- Outdoors with a tool but no materials. The top recipe lacks a usable plank.
-- Only a second recipe can be made, from what is on a shelf in a shop six tiles away.
do
    local W=loadTest and loadTest("autopilot/craft_world.lua") or assert(loadfile("tests/autopilot/craft_world.lua"))()
    local Kit=require "SecondNature/Autopilot/CraftKit"
    local Work=require "SecondNature/Core/Runtime/Work"
    local transfer=ISInventoryTransferUtil.newInventoryTransferAction
    local lists,radius,buildings=ArrayList,Options.searchRadius,Options.searchBuildings
    local loot,search,serverOptions=SafeHouse.isSafehouseAllowLoot,Options.searchNearby,getServerOptions
    function getServerOptions() return {getBoolean=function() return false end} end
    Perks.Carving={id="Carving",getId=function() return "Carving" end,getName=function() return "Carving" end,
        getXpForLevel=function() return 100 end,getTotalXpForLevel=function(_,level) return level*100 end}
    T.client=true
    for _,mode in ipairs({"scout","first-cancelled","first-unconfirmed","shop","same-house","in-reach","off","far","private","blocked","taken","refused","revoked"}) do
        newYard()
        World.edge("door",14,7,15,7,0)
        World.room(World.record(15,4,5,5),"shop",15,4,5,5,0)
        local world=W.install(T,{
            {name="CarveSmallHandlesFromPlank",time=500,perks={Carving=10},levels={Carving=1},surface=true,
                slots={{types={"Base.HuntingKnife"},keep=true},{types={"Base.Plank"}}},outputs={{type="Base.SmallHandle",count=12}}},
            {name="CarveWoodenSpoon",time=100,perks={Carving=10},levels={Carving=1},surface=true,
                slots={{types={"Base.HuntingKnife"},keep=true},{types={"Base.SmallHandle"}}},outputs={{type="Base.WoodenSpoon"}}},
        })
        -- World needs a clearable list; the recipe double reads the same list as .items.
        ArrayList.new=function() local list=lists.new(); list.items=list.values; return list end
        world.surface={}
        Kit.reset()
        local p=survivor()
        p.xpOf={}
        if mode~="shop" and mode~="same-house" then p.square=World.square(11,7,0) end
        local origin,level=p.square,p.getPerkLevel
        function p:getPerkLevel(perk) return perk==Perks.Carving and 1 or level(self,perk) end
        local crate=shelf(mode=="in-reach" and 12 or 17,7,0)
        p.available={crate}
        if mode=="in-reach" then p.nearby={crate} end
        p.pathBlocked=mode=="blocked"
        T.add(p.inventory,W.item(T,"Base.HuntingKnife"))
        local stock={}
        for i=1,12 do stock[i]=T.add(crate,W.item(T,"Base.SmallHandle")) end
        -- The first trip can start, even reach its shelf, without bringing back a single plank.
        local preferred,attempts=nil,0
        if mode=="first-cancelled" or mode=="first-unconfirmed" then
            preferred=shelf(14,7,0)
            p.available[2]=preferred
            for _=1,12 do T.add(preferred,W.item(T,"Base.Plank")) end
            ISInventoryTransferUtil.newInventoryTransferAction=function(player,item,source,dest)
                local action=transfer(player,item,source,dest)
                if source==preferred then
                    attempts=attempts+1
                    if mode=="first-cancelled" then function action:isValid() return false end
                    else action.effect=function() end end
                end
                return action
            end
        end
        SafeHouse.isSafehouseAllowLoot=function() return mode~="private" end
        Options.searchNearby=function() return mode~="off" end
        Options.searchBuildings=function() return mode=="shop" end
        Options.searchRadius=function() return mode=="far" and 2 or 10 end
        assert(C.start(p,"plan",false,"carving"))
        local state=C.stateFor(p)
        Recovery.setAway(p,state,true)
        Danger.quietFor(Body.of(p),T.now); quiet(p,200)
        local chose,entered,arrived,home
        for i=1,90 do
            Work.endFrame()
            Work.tick(10,4)
            T.tick(p)
            local trip=state.excursion
            if not chose and trip and trip.target.container==crate then
                assert(trip.kind=="craft:CarveWoodenSpoon:2")
                chose=i
                if mode=="revoked" then SafeHouse.isSafehouseAllowLoot=function() return false end end
                if mode=="refused" then p.inventory.reject=true end
                if mode=="taken" then while #crate.items>0 do T.remove(crate,crate.items[1]) end end
            end
            if p.square:getX()>=15 then entered=entered or i end
            for _,item in ipairs(stock) do
                if item:getContainer()==p.inventory then arrived=arrived or i end
            end
            if entered and p.square==origin then home=home or i end
            if world.made.CarveWoodenSpoon then break end
        end
        local queued=count(p,"ISInventoryTransferAction")
        ISInventoryTransferUtil.newInventoryTransferAction=transfer
        if preferred then
            assert(attempts==1 and #preferred.items==12 and chose and entered and arrived and home,
                "an admitted but unfulfilled trip must not starve other recipes")
            assert(queued==2 and #crate.items==11 and world.made.CarveWoodenSpoon==1 and p.xpOf.Carving==10)
        elseif mode=="scout" or mode=="shop" then
            assert(chose and entered and arrived and home and chose<entered and entered<arrived and arrived<home,
                "a missed plank search must yield to a reachable ingredient for another recipe")
            assert(queued==1 and #crate.items==11 and world.made.CarveWoodenSpoon==1 and p.xpOf.Carving==10)
        elseif mode=="in-reach" then
            assert(not chose and count(p,"ISWalkToTimedAction")==0 and world.made.CarveWoodenSpoon==1)
        else
            assert(not arrived and not world.made.CarveWoodenSpoon)
            if mode~="refused" then assert(queued==0) end
            if mode=="blocked" then assert(chose and not entered and #crate.items==12)
            elseif mode=="taken" then assert(chose and entered and home and #crate.items==0)
            elseif mode=="refused" then assert(chose and entered and queued>0 and #crate.items==12)
            elseif mode=="revoked" then assert(chose and #crate.items==12)
            else assert(not chose and count(p,"ISWalkToTimedAction")==0 and #crate.items==12) end
        end
        C.stop(p)
    end
    SafeHouse.isSafehouseAllowLoot,Options.searchNearby,T.client,Perks.Carving=loot,search,false,nil
    getServerOptions,ArrayList,Options.searchRadius,Options.searchBuildings=serverOptions,lists,radius,buildings
end
print("PASS an outdoor plan scouts the next craftable recipe after a miss; permission, reach and stock still gate the transfer")

-- Two other ways a plan asks for supplies: a chore's tool and a part's tool tag.
-- Start outside at x=11. The only matching tool is across the door at x=14/15.
do
    local clothes=loadTest and loadTest("autopilot/chores_game.lua") or assert(loadfile("tests/autopilot/chores_game.lua"))()
    local cars=loadTest and loadTest("autopilot/vehicle_game.lua") or assert(loadfile("tests/autopilot/vehicle_game.lua"))()
    local VehicleWork=require "SecondNature/Autopilot/VehicleWork"
    local lists=ArrayList
    for _,tag in ipairs({"SCISSORS","SHARP_KNIFE","RIP_CLOTHING_COTTON","RIP_CLOTHING_DENIM","RIP_CLOTHING_LEATHER"}) do ItemTag[tag]=tag end
    clothes.crafting(T)
    ArrayList.new=function() local list=lists.new(); list.items=list.values; return list end
    Options.searchBuildings=function() return true end
    Options.minChance=function() return 100 end
    Options.keepBroken=function() return true end
    Options.repairFirst=function() return false end
    local function rip(p,crate)
        -- One beyond the five kept, and denim needs a cutter.
        for i=1,6 do
            T.add(p.inventory,clothes.clothing(T,{name="Jeans",fullType="Base.Trousers_Jeans",tags={RIP_CLOTHING_DENIM=true}}))
        end
        return T.add(crate,clothes.item(T,"Base.Scissors",{tags={SCISSORS=true}})), "cutter"
    end
    local function mechanics(p,crate)
        local world={cars={},floor={}}
        cars.install(T,world)
        cars.equip(T,world,p)
        p.level,p.xpOf=1,{Mechanics=0,Electricity=0}
        local level=p.getPerkLevel
        function p:getPerkLevel(which) return which==Perks.Mechanics and 1 or level(self,which) end
        local car=cars.car(T,world,{x=12,y=7,parts={"TireFrontLeft","BrakeFrontLeft","SuspensionFrontLeft"}})
        world.cars={car}
        local cellOf=getCell
        function getCell()
            local cell=cellOf()
            function cell:getVehicles()
                return {iterator=function()
                    local nextCar=car
                    return {hasNext=function() return nextCar~=nil end, next=function() nextCar=nil; return car end}
                end}
            end
            return cell
        end
        cars.tool(T,p.inventory,"Jack","Base.Jack",{})
        VehicleWork.designate(p,car)
        return cars.tool(T,crate,"Lug wrench","Base.LugWrench",{["base:lugwrench"]=true}), "vtool:base:lugwrench"
    end
    for _,job in ipairs({"rip","mechanics"}) do
        for _,enabled in ipairs({false,true}) do
            newYard()
            World.edge("door",14,7,15,7,0)
            World.room(World.record(15,4,5,5),"shop",15,4,5,5,0)
            local p,crate=survivor(),shelf(17,7,0)
            local origin=World.square(11,7,0)
            p.square,p.available,p.sitting,p.noXP=origin,{crate},false,true
            local setup=job=="rip" and rip or mechanics
            local tool,kind=setup(p,crate)
            Options.searchNearby=function() return enabled end
            assert(C.start(p,"plan",false,job))
            local state=C.stateFor(p)
            Recovery.setAway(p,state,true)
            Danger.quietFor(Body.of(p),T.now)
            quiet(p,200)
            local chose,entered
            for i=1,45 do
                T.tick(p)
                local trip=state.excursion
                if trip and trip.target.container==crate and trip.kind==kind then chose=chose or i end
                if p.square:getX()>=15 then entered=entered or i end
                if tool:getContainer()==p.inventory then break end
            end
            if enabled then
                assert(chose and entered and chose<=entered and tool:getContainer()==p.inventory, job..": scout into the shop and collect its tool")
            else
                assert(not chose and not entered and p.square==origin and crate:contains(tool), job..": no trip with scouting off")
            end
            C.stop(p)
        end
    end
end
print("PASS Rip and Mechanics enter the shop for their own missing tools only with scouting enabled")
