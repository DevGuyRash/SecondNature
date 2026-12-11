-- Recovery left in charge: who is at the controls, how dangerous it is, what
-- may be done about which need, and that it never quietly gives up. Waiting
-- times here are the production ones.
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil
local T,C,Q=SecondNatureTest,SecondNatureTest.controller,ISTimedActionQueue
local N,O,Presence=require "SecondNature/Autopilot/Nearby",require "SecondNature/Autopilot/Options",SecondNatureTest.presence
local Facts=require "SecondNature/Autopilot/WellnessFacts"
for key,value in pairs(T.presencePolicy) do Presence.policy[key]=value end
function getModInfoByID() return {getModVersion=function() return Facts.version end} end
function getGameSpeed() return 1 end
BehaviorResult={Failed="Failed",Succeeded="Succeeded"}
CharacterStat.STRESS,CharacterStat.UNHAPPINESS="STRESS","UNHAPPINESS"
O.practiceCare=function() return true end
local scout=false
O.searchNearby=function() return scout end
ISWalkToTimedAction={new=function(_,p) return T.action(p,"ISWalkToTimedAction") end}
luautils={walkAdj=function(p) Q.add(ISWalkToTimedAction:new(p)); return true end}
local sounds={}
function getSoundManager() return {playUISound=function(_,name) sounds[#sounds+1]=name end} end
local function queue(p) return Q.getTimedActionQueue(p).queue end
local function step(p,n,ms) for _=1,n or 1 do T.now=T.now+(ms or 250); C.update(p) end end
local function count(p,kind) local n=0; for _,k in ipairs(p.history) do if k==kind then n=n+1 end end; return n end
local function passed(text) print("PASS "..text) end
local function survivor()
    local p=T.playerNew()
    p.sitting=true
    function p:getPrimaryHandItem() end
    function p:getSecondaryHandItem() end
    return p
end
local function begin(p) assert(C.start(p,"recovery",false)) end
local function seconds(p,s) step(p,s*4) end
local function issue(p,id) for _,i in ipairs(C.outlook(p).issues) do if i.id==id then return i end end end
local function alerted(p,text) for _,a in ipairs(p.alerts) do if a.detail:find(text,1,true) then return true end end return false end

-- Presence ------------------------------------------------------------------
do
    local p=survivor(); p.sitting=false
    p.values.ENDURANCE=.5
    begin(p)
    seconds(p,8)
    assert(not p.sitting,"Someone thinking for a few seconds is not sat down")
    seconds(p,6)
    assert(p.sitting,"Left alone, the survivor rests")
    C.stop(p)
end
do
    -- The second moodle is worth a short walk sooner than the first.
    scout=true
    local find=N.find
    local shelf=T.container(6,0)
    N.find=function(_,kind) if kind=="water" then return {key="water:6",square=shelf.square,container=shelf} end end
    local function waits(moodle)
        local p=survivor(); p.values.THIRST,p.thirstMoodle=.3,moodle
        begin(p)
        for tenth=1,200 do step(p,1); if count(p,"ISWalkToTimedAction")>0 then C.stop(p); return tenth/4 end end
        C.stop(p)
    end
    local first,second,third=waits(1),waits(2),waits(3)
    assert(third<second and second<first,tostring(third).." "..tostring(second).." "..tostring(first))
    assert(third<4 and second>=5 and first>=15)
    -- A hand on the mouse is someone who is there.
    local p=survivor(); p.values.THIRST,p.thirstMoodle=.3,1
    local x=0
    function getMouseX() return x end
    function getMouseY() return 0 end
    begin(p)
    for _=1,160 do x=x+1; step(p,1) end
    assert(count(p,"ISWalkToTimedAction")==0,"Nobody is walked off while they use the mouse")
    seconds(p,20)
    assert(count(p,"ISWalkToTimedAction")==1)
    C.stop(p)
    getMouseX,getMouseY=nil,nil
    -- A need the game does not even show is only worth a walk for someone away.
    p=survivor(); p.values.THIRST=.12
    begin(p); seconds(p,100)
    assert(count(p,"ISWalkToTimedAction")==0)
    C.setAway(p,true); seconds(p,3)
    assert(count(p,"ISWalkToTimedAction")==1 and C.status(p).away,"Going AFK starts full care now")
    C.stop(p)
    N.find=find; scout=false
end
do
    local p=survivor(); begin(p)
    C.setAway(p,true); assert(C.status(p).away)
    p.movementInput=true; step(p); p.movementInput=false; step(p)
    assert(not C.status(p).away,"A step takes it back")
    step(p,100,2000)
    assert(C.status(p).away,"And minutes without input count as away")
    C.stop(p)
end
passed("small help while someone is there, everything once they are gone")

-- Danger --------------------------------------------------------------------
for _,mode in ipairs({"recovery","meditation"}) do
    local p=survivor()
    local bottle=T.add(p.inventory,T.water({thirst=-.8}))
    if mode=="recovery" then begin(p) else assert(C.start(p,mode,false)); step(p,8) end
    local practice=queue(p)[1]
    p.zombies=1; p.values.THIRST,p.thirstMoodle=.3,2
    step(p,2)
    if practice then assert(practice.stopped,"Nobody meditates in view of a zombie") end
    step(p,12)
    assert(queue(p)[1] and queue(p)[1].Type=="drink","The bottle in hand is still drunk: "..mode.." "..C.status(p).message)
    queue(p)[1]:perform(); p.thirstMoodle=0
    assert(bottle.fluid:getAmount()<1)
    step(p,40)
    assert(not queue(p)[1] and C.status(p).phase=="recovery-paused" and C.status(p).message:find("zombies are nearby",1,true),C.status(p).message)
    p.zombies,p.chasing=1,1; p.values.THIRST,p.thirstMoodle=.6,4
    step(p,20)
    assert(not queue(p)[1] and C.status(p).active,"Being chased is the player's business")
    C.stop(p)
end
do
    -- In view of zombies, only someone dying of thirst is walked anywhere.
    scout=true
    local find=N.find
    local shelf=T.container(6,0)
    N.find=function(_,kind) if kind=="water" then return {key="water:6",square=shelf.square,container=shelf} end end
    local p=survivor(); p.zombies=1; p.values.THIRST,p.thirstMoodle=.5,3
    begin(p); C.setAway(p,true); seconds(p,20)
    assert(count(p,"ISWalkToTimedAction")==0)
    p.thirstMoodle=4; seconds(p,5)
    assert(count(p,"ISWalkToTimedAction")==1)
    C.stop(p); N.find=find; scout=false
end
passed("a zombie in view holds the survivor still without starving them, in every job")

-- First aid -----------------------------------------------------------------
BodyPartType=BodyPartType or {}
BodyPartType.getDisplayName=function() return "Left Forearm" end
local function part(fields)
    local b=fields or {}
    function b:bleeding() return self.blood==true end
    function b:bandaged() return self.cover==true end
    function b:isBandageDirty() return self.filthy==true end
    function b:scratched() return self.scratch==true end
    function b:isCut() return self.open==true end
    function b:deepWounded() return self.deep==true end
    function b:getBurnTime() return self.burn or 0 end
    function b:getBleedingTime() return self.blood and 1 or 0 end
    function b:bitten() return false end
    function b:HasInjury() return self.open or self.scratch or self.blood or false end
    function b:getType() return 1 end
    function b:getStiffness() return 0 end
    function b:haveGlass() return false end
    function b:haveBullet() return false end
    function b:isInfectedWound() return false end
    function b:stitched() return false end
    function b:getStitchTime() return 0 end
    function b:getDeepWoundTime() return self.deep and 10 or 0 end
    function b:getCutTime() return self.open and 10 or 0 end
    function b:getScratchTime() return self.scratch and 10 or 0 end
    function b:getBiteTime() return 0 end
    function b:getFractureTime() return 0 end
    function b:getSplintFactor() return 0 end
    function b:isNeedBurnWash() return false end
    function b:getAlcoholLevel() return 0 end
    function b:getPlantainFactor() return 0 end
    function b:getComfreyFactor() return 0 end
    function b:getGarlicFactor() return 0 end
    return b
end
local function bandage(p,name,alcohol)
    local item=T.add(p.inventory,T.item("Normal",{}))
    item.getBandagePower=function() return 4 end
    item.getType=function() return name end
    item.isAlcoholic=function() return alcohol==true end
    item.isInfected=function() return false end
    return item
end
local refuse=false
local function drop(p,item)
    for index,entry in ipairs(p.inventory.items) do if entry==item then table.remove(p.inventory.items,index); item.container=nil; return end end
end
ISApplyBandage={new=function(_,doctor,patient,item,wound,apply)
    assert(doctor==patient)
    local a
    a=T.action(doctor,apply and "bandage" or "unbandage",function()
        if refuse then return end
        if apply then
            wound.cover,wound.filthy,wound.blood=true,nil,nil
            drop(doctor,item)
        else wound.cover=nil end
    end)
    a.item=item
    return a
end}
local function wounded(p,list)
    function p:getBodyDamage()
        return {getOverallBodyHealth=function() return p.health or 100 end,
            getNumPartsBleeding=function() local n=0; for _,b in ipairs(list) do if b.blood and not b.cover then n=n+1 end end return n end,
            getBodyParts=function() return T.list(list) end, isInfected=function() return false end, getNumPartsBitten=function() return 0 end}
    end
end
do
    local option=O.takeOver
    O.takeOver=function() return true end
    for _,case in ipairs({"bleeding","bag","no room","refused transfer","no dressing","present","being treated","combat","asleep","first aid off"}) do
        local p=survivor()
        local wound=part({blood=true,open=true})
        wounded(p,{wound})
        local dressing=case~="no dressing" and bandage(p,"Bandage")
        if case=="bag" or case=="no room" or case=="refused transfer" then
            local bag=T.container()
            bag.root=p.inventory
            T.add(p.inventory,T.item("InventoryContainer",{inventory=bag}))
            T.remove(p.inventory,dressing)
            T.add(bag,dressing)
            p.inventory.full=case=="no room"
            p.inventory.reject=case=="refused transfer"
        end
        local work=T.action(p,"ISReadABook")
        if case=="being treated" then
            work=T.action(p,"ISApplyBandage")
            work.otherPlayer,work.bodyPart=p,wound
        end
        if case=="combat" then p.zombies,p.chasing=1,1 end
        local setting=O.firstAid
        if case=="first aid off" then O.firstAid=function() return false end end
        Q.add(work)
        begin(p)
        p.asleep=case=="asleep"
        if case~="present" then C.setAway(p,true) end
        seconds(p,12)
        if case=="bleeding" or case=="bag" then
            if case=="bag" then
                local transfer=queue(p)[1]
                assert(transfer and transfer.Type=="ISInventoryTransferAction" and transfer:isValid(),"A bagged dressing is transferred first")
                transfer:perform()
                assert(dressing:getContainer()==p.inventory)
                seconds(p,3)
            end
            local aid=queue(p)[1]
            assert(work.stopped and aid and aid.Type=="bandage" and aid.item==dressing,"The foreign job yields to a real dressing")
            aid:perform()
            assert(wound.cover and not wound.blood,"The dressing stops the bleeding")
        else
            assert(queue(p)[1]==work and not work.stopped and not wound.cover,case..": leave the running job alone")
        end
        C.stop(p)
        O.firstAid=setting
    end
    O.takeOver=option
end
passed("away and bleeding, a runnable dressing interrupts work while unavailable care, active care, combat and the player keep the queue")
do
    local p=survivor()
    local arm,leg=part({open=true,scratch=true}),part({blood=true,open=true})
    wounded(p,{arm,leg})
    local rag=bandage(p,"RippedSheetsDirty"); local clean=bandage(p,"Bandage"); local best=bandage(p,"AlcoholBandage",true)
    begin(p); step(p,12)
    local a=queue(p)[1]
    assert(a and a.Type=="bandage" and a.item==best,"Bleeding first, with the best dressing carried")
    a:perform(); assert(leg.cover)
    step(p,8); assert(not queue(p)[1],"A scratch waits until nobody needs the hands")
    seconds(p,14)
    a=queue(p)[1]; assert(a and a.Type=="bandage" and a.item==clean); a:perform()
    arm.filthy=true; seconds(p,20)
    assert(not queue(p)[1],"A dirty dressing is not swapped for a dirty rag")
    bandage(p,"Bandage"); seconds(p,20)
    a=queue(p)[1]; assert(a and a.Type=="unbandage"); a:perform(); seconds(p,3)
    a=queue(p)[1]; assert(a and a.Type=="bandage"); a:perform()
    assert(rag and C.status(p).active)
    C.stop(p)
end
do
    local p=survivor()
    local leg=part({blood=true}); wounded(p,{leg})
    local bottle=T.add(p.inventory,T.water({thirst=-.8}))
    p.values.THIRST,p.thirstMoodle=.3,2
    begin(p); step(p,10)
    assert(queue(p)[1] and queue(p)[1].Type=="drink","Bleeding does not switch off drinking")
    queue(p)[1]:perform(); p.thirstMoodle=0
    seconds(p,12)
    assert(alerted(p,"no bandage") and issue(p,"bleeding").severity==3 and C.status(p).aidNotice and bottle)
    local rag=bandage(p,"RippedSheetsDirty"); seconds(p,8)
    assert(queue(p)[1] and queue(p)[1].item==rag,"A dirty rag still stops blood")
    queue(p)[1]:perform(); seconds(p,12)
    assert(#C.status(p).alerts==0)
    C.stop(p)
end
do
    local p=survivor(); local leg=part({}); wounded(p,{leg}); bandage(p,"Bandage")
    assert(C.start(p,"meditation",false)); step(p,8)
    local practice=queue(p)[1]; assert(practice and practice.Type=="Meditation")
    leg.blood=true; step(p,14)
    assert(practice.stopped and queue(p)[1] and queue(p)[1].Type=="bandage","Training stops for a bandage and goes on")
    queue(p)[1]:perform(); step(p,60)
    assert(queue(p)[1] and queue(p)[1].Type=="Meditation",C.status(p).message)
    C.stop(p)
end
do
    -- Refused by the game or a server: one bottle, not one bandage after another.
    local p=survivor(); local leg=part({blood=true}); wounded(p,{leg})
    bandage(p,"Bandage"); bandage(p,"Bandage"); bandage(p,"Bandage")
    local bottle=T.add(p.inventory,T.water({thirst=-.8}))
    p.values.THIRST,p.thirstMoodle=.9,4
    refuse=true
    begin(p)
    for _=1,480 do step(p); if queue(p)[1] then queue(p)[1]:perform() end end
    assert(count(p,"bandage")<=4 and bottle.fluid:getAmount()<1,"tries "..count(p,"bandage"))
    refuse=false; p.thirstMoodle=0
    for _=1,1600 do step(p); if queue(p)[1] then queue(p)[1]:perform() end end
    assert(leg.cover and count(p,"bandage")<=6)
    C.stop(p)
end
do
    -- Burns are dressed; an unstitched deep wound does not eat every bandage.
    local p=survivor()
    local burn,deep=part({burn=10}),part({deep=true,cover=true,filthy=true,open=true})
    wounded(p,{burn,deep})
    for _=1,4 do bandage(p,"Bandage") end
    begin(p)
    for _=1,400 do step(p); if queue(p)[1] then queue(p)[1]:perform() end end
    assert(burn.cover and deep.cover and deep.filthy and count(p,"bandage")==1 and count(p,"unbandage")==0)
    O.firstAid=function() return false end
    burn.cover=nil; seconds(p,40); assert(count(p,"bandage")==1,"Off means off")
    O.firstAid=function() return true end
    C.stop(p)
end
do
    -- Auto All's own Auto Medicine at work: nothing slipped in between, unless
    -- a wound has bled undressed for half a minute. Its other jobs leave room
    -- for a bleeding wound only.
    local p=survivor(); local arm=part({open=true,scratch=true}); wounded(p,{arm}); bandage(p,"Bandage")
    AutoAll={isRunning=function() return true end,tasks={[0]={kind="medicine"}}}
    function p:getPlayerNum() return 0 end
    begin(p); C.setAway(p,true); seconds(p,20)
    assert(count(p,"bandage")==0,"Auto Medicine's wound is left to it")
    arm.blood=true; seconds(p,10)
    assert(count(p,"bandage")==0,"a fresh bleed is Auto Medicine's to dress first")
    seconds(p,30)
    assert(count(p,"bandage")==1,"bleeding that cannot wait is dressed")
    queue(p)[1]:perform()
    local leg=part({open=true,scratch=true}); wounded(p,{arm,leg}); bandage(p,"Bandage")
    AutoAll.tasks[0].kind="exercise"; seconds(p,20)
    assert(count(p,"bandage")==1,"a scratch waits while Auto All exercises")
    AutoAll=nil; seconds(p,20)
    assert(count(p,"bandage")==2,"and is dressed once Auto All is done")
    C.stop(p)
end
do
    -- Auto Medicine running, a deep wound bleeding and a suture needle carried:
    -- after half a minute it still gets a dressing, not a wait behind the stitches.
    local p=survivor(); local arm=part({deep=true,blood=true,open=true}); wounded(p,{arm}); bandage(p,"Bandage")
    local needle=T.add(p.inventory,T.item("Normal",{})); needle.getType=function() return "SutureNeedle" end
    AutoAll={isRunning=function() return true end,tasks={[0]={kind="medicine"}}}
    function p:getPlayerNum() return 0 end
    begin(p); C.setAway(p,true); seconds(p,45)
    assert(count(p,"bandage")==1,"bleeding that cannot wait is dressed even with stitches at hand")
    AutoAll=nil; C.stop(p)
end
for _,mode in ipairs({"recovery","meditation"}) do
    -- Hurt on an errand: nothing may wait for the end of a trip that cannot go on.
    scout=true
    local find=N.find
    local shelf=T.container(6,0)
    N.find=function(_,kind) if kind=="water" then return {key="water:6",square=shelf.square,container=shelf} end end
    local p=survivor(); p.values.THIRST,p.thirstMoodle=.6,3
    local leg=part({}); wounded(p,{leg}); local dressing=bandage(p,"Bandage")
    if mode=="recovery" then begin(p); C.setAway(p,true) else assert(C.start(p,mode,false)) end
    for _=1,60 do
        step(p)
        local a=queue(p)[1]
        if a and a.Type=="ISWalkToTimedAction" then break elseif a then a:perform() end
    end
    assert(queue(p)[1] and queue(p)[1].Type=="ISWalkToTimedAction",C.status(p).message)
    leg.blood=true
    for _=1,120 do step(p); local a=queue(p)[1]; if a and a.Type=="bandage" then a:perform() end end
    assert(leg.cover and dressing,mode..": "..C.status(p).message)
    C.stop(p); N.find=find; scout=false
end
do
    -- Cut short by a step or a zombie: the next try is soon, not in ten minutes.
    local p=survivor(); local leg=part({blood=true}); wounded(p,{leg}); bandage(p,"Bandage")
    begin(p)
    local waited=0
    for _=1,6 do
        waited=0
        while not (queue(p)[1] and queue(p)[1].Type=="bandage") do step(p); waited=waited+.25; assert(waited<30,"waited "..waited) end
        p.movementInput=true; step(p); p.movementInput=false
    end
    C.stop(p)
end
do
    -- Danger on an errand: the survivor does not settle down halfway.
    scout=true
    local find=N.find
    local shelf=T.container(6,0)
    N.find=function(_,kind) if kind=="water" then return {key="water:6",square=shelf.square,container=shelf} end end
    for _,mode in ipairs({"recovery","meditation"}) do
        local p=survivor(); p.values.THIRST,p.thirstMoodle=.6,3
        local home,out=p:getSquare(),T.square(3,0)
        T.loadSquare(p,out); T.loadSquare(p,T.square(6,0))
        if mode=="recovery" then begin(p); C.setAway(p,true) else assert(C.start(p,mode,false)) end
        for _=1,60 do step(p); local a=queue(p)[1]; if a and a.Type=="ISWalkToTimedAction" then break elseif a then a:perform() end end
        p.square=out
        for _=1,3 do p.moving=true; step(p) end
        p.moving=false
        p.zombies=1; step(p,20)
        assert(not queue(p)[1],mode)
        p.zombies,p.values.THIRST,p.thirstMoodle=0,0,0
        local target
        ISWalkToTimedAction={new=function(_,q,square) target=square; return T.action(q,"ISWalkToTimedAction") end}
        for _=1,160 do step(p); if target then break end; local a=queue(p)[1]; if a and a.Type=="stand" then a:perform() end end
        assert(target and target:getX()==home:getX(),mode..": "..C.status(p).message.." "..tostring(target and target:getX()))
        C.stop(p)
        ISWalkToTimedAction={new=function(_,q) return T.action(q,"ISWalkToTimedAction") end}
    end
    N.find=find; scout=false
end
passed("bleeding is treated, not waited out")

-- Never quietly gives up ----------------------------------------------------
do
    local p=survivor(); begin(p)
    for n=1,4 do
        C.giveUp(p,"The return walk did not settle.")
        assert(C.status(p).active,"Only Stop ends Autopilot")
        seconds(p,6)
    end
    assert(alerted(p,"did not settle"),"Trouble that keeps coming back is announced")
    local bottle=T.add(p.inventory,T.water({thirst=-.8})); p.values.THIRST,p.thirstMoodle=.3,2
    seconds(p,6); assert(queue(p)[1] and queue(p)[1].Type=="drink" and bottle,"Care at hand goes on meanwhile")
    C.stop(p,"You stopped Second Nature.")
    assert(not C.status(p).active)
    assert(C.start(p,"meditation",false)); C.giveUp(p,"Training cannot go on.")
    assert(not C.status(p).active,"Training still says why and ends")
end
do
    scout=true
    local find,known=N.find,require("SecondNature/Autopilot/SurvivalRoute").known
    local n=0
    N.find=function(_,kind,_,_,rejected)
        if kind~="water" then return end
        for index=1,9 do
            local key="water:"..index
            if not rejected[key] then
                local shelf=T.container(index,3)
                return {key=key,square=shelf.square,container=shelf}
            end
        end
    end
    local p=survivor(); p.values.THIRST,p.thirstMoodle=.6,3
    begin(p); C.setAway(p,true)
    for _=1,400 do
        step(p)
        local a=queue(p)[1]
        if a and a.Type=="ISWalkToTimedAction" then n=n+1; a.result=BehaviorResult.Failed; a:forceStop()
        elseif a then a:perform() end
        if C.status(p).boxedIn then break end
    end
    assert(n>=4 and C.status(p).boxedIn and issue(p,"boxed"),"Walk after walk failing from one spot is noticed, walks="..n)
    local far=T.square(3,0)
    T.loadSquare(p,far); p.square=far
    seconds(p,12)
    assert(not C.status(p).boxedIn,"Moving off the spot ends it")
    for _,a in ipairs(C.status(p).alerts) do assert(not a.text:find("Cannot walk to any",1,true)) end
    C.stop(p); N.find=find; scout=false
end
do
    -- Something the game will not start must not be picked again forever.
    local p=survivor(); p.values.HUNGER,p.hungerMoodle=.6,3
    local refused=T.add(p.inventory,T.item("Food",{hunger=-.6,baseHunger=-.6}))
    local other=T.add(p.inventory,T.item("Food",{hunger=-.3,baseHunger=-.3}))
    local Consumables=require "SecondNature/Autopilot/Consumables"
    local consume=Consumables.consume
    Consumables.consume=function(player,item,kind) if item==refused then return false end return consume(player,item,kind) end
    begin(p)
    for _=1,200 do step(p); if queue(p)[1] then queue(p)[1]:perform(); break end end
    assert(count(p,"eat")==1 and other:getHungerChange()>-.3,"The next meal is eaten instead")
    Consumables.consume=consume
    C.stop(p)
end
do
    -- A bug is logged, waited out and announced; the survivor is not dropped.
    local p=survivor(); begin(p)
    local vehicle=p.getVehicle
    function p:getVehicle() error("test error") end
    for _=1,200 do T.now=T.now+250; Events.OnPlayerUpdate.callback(p) end
    assert(C.status(p).active and alerted(p,"keeps retrying") and p.data.SecondNatureResume=="recovery")
    p.getVehicle=vehicle
    T.add(p.inventory,T.water({thirst=-.8})); p.values.THIRST,p.thirstMoodle=.5,3
    for _=1,300 do T.now=T.now+250; Events.OnPlayerUpdate.callback(p); if queue(p)[1] then break end end
    assert(queue(p)[1] and queue(p)[1].Type=="drink")
    C.stop(p)
end
do
    -- The mode that follows level 10 is Recovery like any other.
    local p=survivor(); p.meditation,p.xp=9,9000
    assert(C.start(p,"meditation",false)); p.meditation,p.xp=10,10000
    for _=1,40 do step(p); if queue(p)[1] then queue(p)[1]:perform() end end
    assert(C.status(p).mode=="recovery" and p.data.SecondNatureResume=="recovery",C.status(p).mode)
    C.stop(p)
end
do
    local p=survivor()
    p.data.SecondNatureRecovery=true
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(p) end
    assert(C.status(p).active and C.status(p).mode=="recovery","On when they left, on when they are back")
    -- The pre-0.7.7 key (Autopilot only) is read once and replaced by the job key.
    assert(p.data.SecondNatureRecovery==nil and p.data.SecondNatureResume=="recovery")
    C.stop(p); assert(p.data.SecondNatureRecovery==nil and p.data.SecondNatureResume==nil)
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(p) end
    assert(not C.status(p).active,"Stopped stays stopped")
    p=survivor(); p.data.SecondNatureResume="recovery"
    O.resumeRecovery=function() return false end
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(p) end
    assert(not C.status(p).active)
    O.resumeRecovery=function() return true end
end
do
    -- Any job left running carries on after loading: here Meditation training.
    local p=survivor()
    assert(C.start(p,"meditation",false) and p.data.SecondNatureResume=="meditation", tostring(p.data.SecondNatureResume))
    local fresh=survivor(); fresh.data.SecondNatureResume=p.data.SecondNatureResume
    C.stop(p)
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(fresh) end
    assert(C.status(fresh).active and C.status(fresh).mode=="meditation", tostring(C.status(fresh).mode))
    C.stop(fresh); assert(fresh.data.SecondNatureResume==nil,"Stop ends it for good")
    -- A tier job keeps its tier.
    local R=require "SecondNature/Autopilot/Recovery"
    local tiered=survivor(); R.rememberJob(tiered,"meditateTo",2)
    local mode,tier=R.rememberedJob(tiered)
    assert(tiered.data.SecondNatureResume=="meditateTo:2" and mode=="meditateTo" and tier==2)
    -- After an automatic rejoin with nothing left running, Autopilot takes over;
    -- after one the player made, nothing starts.
    local automatic=true
    package.loaded["SecondNature/Autopilot/Rejoin"]={takeAutomaticJoin=function() local was=automatic; automatic=false; return was end}
    O.rejoinAutopilot=function() return true end
    local idle=survivor()
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(idle) end
    assert(C.status(idle).active and C.status(idle).mode=="recovery","nobody at the keyboard after a rejoin: Autopilot")
    C.stop(idle)
    local manual=survivor()
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(manual) end
    assert(not C.status(manual).active,"a join the player made starts nothing by itself")
    -- With the setting off, an automatic rejoin starts nothing either.
    automatic=true; O.rejoinAutopilot=function() return false end
    local off=survivor()
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(off) end
    assert(not C.status(off).active)
    package.loaded["SecondNature/Autopilot/Rejoin"]=nil
    -- The player's own Stop during the wait before carrying on wins: nothing starts.
    local waiting=survivor(); waiting.data.SecondNatureResume="meditation"
    T.now=T.now+250; Events.OnPlayerUpdate.callback(waiting)
    assert(C.start(waiting,"recovery",false)); C.stop(waiting)
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(waiting) end
    assert(not C.status(waiting).active,"Stop settles what was waiting to carry on")
    -- A job this version no longer knows hands over to Autopilot after about
    -- half a minute (tries 5, 10 and 20 seconds apart) and is forgotten.
    O.rejoinAutopilot=function() return true end
    local stale=survivor(); stale.data.SecondNatureResume="retired-mode"
    local t0=T.now
    for _=1,4000 do T.now=T.now+250; Events.OnPlayerUpdate.callback(stale); if C.status(stale).active then break end end
    assert(C.status(stale).mode=="recovery" and stale.data.SecondNatureResume=="recovery",tostring(stale.data.SecondNatureResume))
    assert(T.now-t0>=35000 and T.now-t0<60000,"hands over after about half a minute: "..(T.now-t0))
    C.stop(stale)
    -- Walking about after loading does not stop Yoga carrying on: the job waits for the player itself.
    local walking=survivor(); walking.yoga={10,100,100}; walking.data.SecondNatureResume="yoga"; walking.moving=true
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(walking) end
    assert(C.status(walking).active and C.status(walking).mode=="yoga",tostring(C.status(walking).mode))
    C.stop(walking)
    -- Lasting trouble (here a vehicle) keeps Yoga from starting: Autopilot stands
    -- in, says so, and Yoga stays the job to carry on with; once it can start,
    -- Autopilot hands back (checked every 15 seconds).
    local blocked=survivor(); blocked.yoga={10,100,100}; blocked.data.SecondNatureResume="yoga"
    local car={}
    function blocked:getVehicle() return car end
    t0=T.now
    for _=1,4000 do T.now=T.now+250; Events.OnPlayerUpdate.callback(blocked); if C.status(blocked).active then break end end
    assert(C.status(blocked).mode=="recovery" and blocked.data.SecondNatureResume=="yoga",tostring(blocked.data.SecondNatureResume))
    local told=blocked.cards[#blocked.cards]
    assert(told and told.title=="Autopilot took over"
        and told.detail=="Could not carry on with Yoga yet: Leave the vehicle first. Back to Yoga as soon as it can start.",
        tostring(told and told.detail))
    for _=1,80 do T.now=T.now+250; Events.OnPlayerUpdate.callback(blocked) end
    assert(C.status(blocked).mode=="recovery","still in the vehicle: Autopilot goes on")
    function blocked:getVehicle() return nil end
    for _=1,80 do T.now=T.now+250; Events.OnPlayerUpdate.callback(blocked); if C.status(blocked).mode=="yoga" then break end end
    assert(C.status(blocked).active and C.status(blocked).mode=="yoga" and blocked.data.SecondNatureResume=="yoga",tostring(C.status(blocked).mode))
    C.stop(blocked)
    -- The player's own Stop while Autopilot stands in ends the wait: nothing comes back.
    local standIn=survivor(); standIn.yoga={10,100,100}; standIn.data.SecondNatureResume="yoga"
    function standIn:getVehicle() return car end
    for _=1,4000 do T.now=T.now+250; Events.OnPlayerUpdate.callback(standIn); if C.status(standIn).active then break end end
    C.stop(standIn); function standIn:getVehicle() return nil end
    for _=1,200 do T.now=T.now+250; Events.OnPlayerUpdate.callback(standIn) end
    assert(not C.status(standIn).active and standIn.data.SecondNatureResume==nil)
    -- With Autopilot after a rejoin off there is no stand-in: the job is tried
    -- for ten minutes, then forgotten.
    O.rejoinAutopilot=function() return false end
    local alone=survivor(); alone.yoga={10,100,100}; alone.data.SecondNatureResume="yoga"
    function alone:getVehicle() return car end
    for _=1,4000 do T.now=T.now+250; Events.OnPlayerUpdate.callback(alone) end
    assert(not C.status(alone).active and alone.data.SecondNatureResume==nil,tostring(alone.data.SecondNatureResume))
    O.rejoinAutopilot=function() return true end
    -- Yoga, Meditation and Both each come back as themselves.
    for _,mode in ipairs({"yoga","meditation","both"}) do
        local left=survivor(); left.yoga={10,100,100}
        assert(C.start(left,mode,false) and left.data.SecondNatureResume==mode)
        local back=survivor(); back.yoga={10,100,100}; back.data.SecondNatureResume=left.data.SecondNatureResume
        C.stop(left)
        for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(back) end
        assert(C.status(back).active and C.status(back).mode==mode,mode.." came back as "..tostring(C.status(back).mode))
        C.stop(back)
    end
end
do
    -- On a server, this computer keeps its own copy of the job: a server that
    -- crashed comes back with the job from its last save (or none), and the
    -- copy, written with every change, wins for the same survivor on the same
    -- server; another survivor's copy is not theirs.
    local R=require "SecondNature/Autopilot/Recovery"
    local files={}
    local oldReader,oldWriter=getFileReader,getFileWriter
    function getFileWriter(name)
        local parts={}
        return {write=function(_,text) parts[#parts+1]=text end,close=function() files[name]=table.concat(parts) end}
    end
    function getFileReader(name)
        local text=files[name]
        if not text then return nil end
        local lines={}
        for line in text:gmatch("[^\n]+") do lines[#lines+1]=line end
        local i=0
        return {readLine=function() i=i+1; return lines[i] end,close=function() end}
    end
    package.loaded["SecondNature/Autopilot/Rejoin"]={load=function() return {ip="10.0.0.5",port="16261",user="Doodle"} end,
        takeAutomaticJoin=function() return true end}
    local function named(first)
        local p=survivor(); p.yoga={10,100,100}
        function p:getUsername() return "Doodle" end
        function p:getDescriptor() return {getForename=function() return first end,getSurname=function() return "Ladd" end} end
        return p
    end
    T.client=true
    local clock=1000
    function getTimestamp() return clock end
    local before=named("Cynthia")
    function before:getHoursSurvived() return 30 end
    assert(C.start(before,"yoga",false))
    local Store=require "SecondNature/Core/Data/Store"
    local kept=Store.load(R.jobFile)
    assert(kept.owner=="10.0.0.5|16261|Doodle|Cynthia Ladd" and kept.job=="yoga" and kept.at=="1000" and kept.hours=="30.000","the copy on this computer")
    clock=1010
    C.stop(before); assert(Store.load(R.jobFile).job=="","Stop clears this computer's copy too")
    clock=1020
    assert(C.start(before,"yoga",false)); local copy=Store.load(R.jobFile)
    -- The server saved before Yoga started (at 900): it still says Meditation.
    local function survivorAt(first, job, at, hours)
        local p=named(first); p.data.SecondNatureResume=job; p.data.SecondNatureResumeAt=at
        function p:getHoursSurvived() return hours end
        return p
    end
    local back=survivorAt("Cynthia","meditation",900,31)
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(back) end
    assert(C.status(back).mode=="yoga","this computer's newer copy wins: "..tostring(C.status(back).mode))
    C.stop(back)
    -- Stopped later from another computer (the server's word is newer): nothing here wins over it.
    Store.save(R.jobFile,copy)
    local elsewhere=survivorAt("Cynthia","meditation",1100,31)
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(elsewhere) end
    assert(C.status(elsewhere).mode=="meditation",tostring(C.status(elsewhere).mode))
    C.stop(elsewhere)
    -- A new Cynthia Ladd after this one died unseen (fewer hours survived): not her job.
    Store.save(R.jobFile,copy)
    local reborn=survivorAt("Cynthia",nil,nil,2)
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(reborn) end
    -- (An automatic rejoin with nothing to carry on: Autopilot, not Yoga.)
    assert(C.status(reborn).mode=="recovery",tostring(C.status(reborn).mode))
    C.stop(reborn)
    -- Another survivor on the same account: their own (server) memory, not the copy.
    Store.save(R.jobFile,copy)
    local other=survivorAt("Beth","meditation",900,31)
    for _=1,40 do T.now=T.now+250; Events.OnPlayerUpdate.callback(other) end
    assert(C.status(other).mode=="meditation",tostring(C.status(other).mode))
    C.stop(other)
    getTimestamp=nil
    T.client=nil
    package.loaded["SecondNature/Autopilot/Rejoin"]=nil
    getFileReader,getFileWriter=oldReader,oldWriter
end
passed("only Stop ends it; setbacks back off, are announced, and the job left running survives a reload or a rejoin")

do
    -- Each bag notice reaches the decision log once, as a warning, whichever job
    -- is running; putting the bags back on reports its own.
    local D=require "SecondNature/Autopilot/DecisionHistory"
    local state={bagPark={notices={"Your bag lies at 3, 4; Second Nature could not place it properly."}}}
    assert(C.logBagNotices(state,"bags-failed")==true and C.logBagNotices(state,"bags-failed")==false)
    state.bagPark.notices[2]="A bag could not be put back on."
    assert(C.logBagNotices(state,"bags-not-restored")==true)
    local log=D.snapshot(state)
    assert(#log==2 and log[1].code=="bags-not-restored" and log[1].level=="warn" and log[2].code=="bags-failed",tostring(log[1] and log[1].code))
end
-- Floors as a player counts them (reported: "floor 1" for a bag set down upstairs).
assert(C.floorText(0)=="" and C.floorText(nil)=="" and C.floorText(1)==", floor 2" and C.floorText(2)==", floor 3"
    and C.floorText(-1)==", basement 1")
passed("bag notices are logged once each, as warnings, with floors counted from the ground floor")

-- Warnings ------------------------------------------------------------------
do
    local p=survivor(); begin(p)
    p.values.HUNGER,p.hungerMoodle=.8,4
    local before=#sounds
    seconds(p,8)
    assert(alerted(p,"nothing to eat") and #sounds==before+1)
    local said=#p.alerts
    seconds(p,60); assert(#p.alerts==said,"Once, not every few seconds")
    seconds(p,90); assert(#p.alerts==said+1,"And again while it lasts")
    T.add(p.inventory,T.item("Food",{hunger=-.9,baseHunger=-.9}))
    for _=1,40 do step(p); if queue(p)[1] then queue(p)[1]:perform(); p.hungerMoodle=0 end end
    assert(#C.status(p).alerts==0,"Over once it is over")
    C.stop(p)
end
do
    local p=survivor(); begin(p); seconds(p,6)
    assert(#p.alerts==0)
    C.setAway(p,true); seconds(p,2)
    assert(alerted(p,"Before you go"),"Leaving with nothing to eat is said at the door")
    C.stop(p)
end
do
    -- A bottle in hand and a menu nobody is there to close.
    local p=survivor(); local bottle=T.add(p.inventory,T.water({thirst=-.8}))
    begin(p); C.setAway(p,true); step(p,4)
    p.contextOpen=true; p.values.THIRST,p.thirstMoodle=.7,3
    for _=1,60 do step(p); if queue(p)[1] then queue(p)[1]:perform(); p.thirstMoodle=0 end end
    assert(bottle.fluid:getAmount()<1,C.status(p).message)
    p.contextOpen=false; C.stop(p)
    -- A queue that never ends, with nothing ready between: still not silent.
    p=survivor(); local work=T.action(p,"Endless"); Q.add(work)
    T.add(p.inventory,T.water({thirst=-.8}))
    begin(p); p.values.THIRST,p.thirstMoodle=.7,3
    seconds(p,150)
    assert(queue(p)[1]==work and not work.stopped and alerted(p,"not getting to drink"))
    C.stop(p); Q.clear(p)
end
passed("trouble is announced once, again while it lasts, and at the moment someone leaves")

-- Looking ahead -------------------------------------------------------------
do
    local Outlook=require "SecondNature/Autopilot/Outlook"
    local hours=100
    getGameTime=function() return {getWorldAgeHours=function() return hours end,getMinutesPerDay=function() return 120 end,
        getNightsSurvived=function() return 1 end,getTimeOfDay=function() return 12 end} end
    local p=survivor()
    p.values.HUNGER,p.values.THIRST=0,0
    for _=1,13 do Outlook.sample(p,T.now); hours=hours+.1; p.values.HUNGER,p.values.THIRST=p.values.HUNGER+.002,p.values.THIRST+.005 end
    assert(math.abs(Outlook.rate(p,"food")-.02)<.001 and math.abs(Outlook.rate(p,"water")-.05)<.001,"Measured, not assumed")
    p.values.HUNGER,p.values.THIRST=.1,.1
    -- 0.6 until starving at 0.02 an hour is 30 game hours; a 0.4 meal adds 20.
    local read=Outlook.read(p,"carried")
    assert(math.abs(read.foodHours-30)<.5 and read.issues[1].severity==3)
    T.add(p.inventory,T.item("Food",{hunger=-.4,baseHunger=-.4}))
    T.add(p.inventory,T.water({thirst=-.5}))
    read=Outlook.read(p,"carried")
    assert(math.abs(read.foodHours-50)<.5 and math.abs(read.waterHours-22)<.5,read.foodHours.." "..read.waterHours)
    -- Two hours of real time per game day: 50 game hours are a little over four.
    assert(read.food=="4h" and Outlook.duration(6)=="30m" and Outlook.duration(24*24)=="2d",read.food)
    p.values.HUNGER=.05
    Outlook.sample(p,T.now); hours=hours+3; Outlook.sample(p,T.now)
    assert(math.abs(Outlook.rate(p,"food")-.02)<.001,"A meal or a long gap is not a rate")
end
passed("what is left is measured against this survivor and told in real time")

-- Last resort ---------------------------------------------------------------
do
    local Fluids=require "SecondNature/Autopilot/Fluids"
    local p=survivor(); p.values.THIRST,p.thirstMoodle=.9,4
    local allow=false
    O.lastResort=function() return allow end
    begin(p); seconds(p,90)
    assert(not Fluids.allowTainted,"Off means off")
    allow=true; step(p,4); assert(Fluids.allowTainted)
    p.thirstMoodle=3; step(p,8); assert(not Fluids.allowTainted,"Ends with the emergency")
    p.thirstMoodle=4; seconds(p,40); assert(not Fluids.allowTainted,"Not in the first minute")
    seconds(p,30); assert(Fluids.allowTainted)
    C.stop(p); assert(not Fluids.allowTainted,"Stop takes the permission back")
    p=survivor(); p.values.THIRST,p.thirstMoodle=.9,4
    T.add(p.inventory,T.water({thirst=-.8}))
    begin(p); p.zombies=1
    for _=1,360 do step(p) end
    assert(not Fluids.allowTainted,"Not while anything clean is left")
    C.stop(p)
    O.lastResort=function() return false end
end
passed("unsafe water only after a minute of dying of thirst, and never otherwise")
do
    -- Raw food on the stove: the outlook says so instead of "no food".
    local p=survivor()
    begin(p); seconds(p,2)
    local before=issue(p,"food")
    assert(before and before.severity==3,"Nothing to eat at all is the worst")
    p:getModData().SecondNatureKitchen={lit=true,stage="cooking",x=0,y=0,z=0,item=1}
    local K=require "SecondNature/Autopilot/Kitchen"
    T.now=T.now+11000
    local stale
    for _,i in ipairs(C.outlook(p).issues) do if i.id=="food" then stale=i end end
    assert(stale and stale.severity==3,"A ledger with no stove seen on is not dinner")
    local lit=K.status; K.status=function() return {on=true,progress=.4} end
    local after
    T.now=T.now+11000 -- past the outlook's ten-second cache
    for _,i in ipairs(C.outlook(p).issues) do if i.id=="food" then after=i end end
    assert(after and after.severity==2 and after.text:find("cooking on the stove",1,true),"Cooking: worth knowing, not an emergency")
    K.status=lit
    p:getModData().SecondNatureKitchen=nil
    C.stop(p)
    passed("food on the stove is not reported as no food")
end
do
    -- Raw food the kitchen can cook counts toward how long food lasts.
    local p=survivor()
    begin(p); seconds(p,2)
    T.now=T.now+11000
    local before=C.outlook(p).foodHours
    local K=require "SecondNature/Autopilot/Kitchen"
    local scan=K.scan
    local raw=T.item("Food",{hunger=-.4,rawDanger=true})
    local cook=O.cookMeals
    K.scan=function() return {stoves={},food={{item=raw}},fridges={},pots={},taps={},ready=0,heats=1} end
    O.cookMeals=function() return true end
    T.now=T.now+11000
    local out=C.outlook(p)
    assert(out.foodHours>before and out.cook,"Cookable raw food adds to the outlook: "..tostring(before).." -> "..tostring(out.foodHours))
    K.scan=function() return {stoves={},food={{item=raw}},fridges={},pots={},taps={},ready=0,heats=0} end
    T.now=T.now+11000
    assert(not C.outlook(p).cook,"Without a stove or grill it is not food yet")
    K.scan,O.cookMeals=scan,cook
    C.stop(p)
    passed("food that can be cooked counts toward how long food lasts")
end
do
    -- One click for one part: that part's care and nothing else, then it
    -- stops, says so, and leaves a remembered Autopilot to resume.
    local p=survivor()
    local arm,leg=part({open=true,scratch=true}),part({open=true,scratch=true})
    wounded(p,{arm,leg}); bandage(p,"Bandage"); bandage(p,"Bandage")
    p:getModData().SecondNatureRecovery=true
    assert(C.treat(p,arm) and C.status(p).mode=="treat")
    step(p,12)
    local a=queue(p)[1]
    assert(a and a.Type=="bandage","the asked part is dressed at once, no waiting for a quiet moment")
    a:perform(); seconds(p,6)
    assert(not C.status(p).active and C.status(p).message=="Left Forearm seen to.",tostring(C.status(p).message))
    assert(arm.cover and not leg.cover and count(p,"bandage")==1,"the other part was not asked for")
    assert(p:getModData().SecondNatureRecovery==true,"Autopilot still resumes after a load")
end
do
    -- Nothing to dress it with: it stops at once and says what is missing.
    local p=survivor(); local arm=part({open=true,scratch=true}); wounded(p,{arm})
    assert(C.treat(p,arm)); seconds(p,6)
    assert(not C.status(p).active and C.status(p).message=="Done as far as it could: the left forearm needs a bandage or a rag.",
        tostring(C.status(p).message))
end
do
    -- The player takes over: a one-off job ends instead of waiting like Autopilot.
    local p=survivor(); local arm,leg=part({open=true,scratch=true}),part({open=true,scratch=true})
    wounded(p,{arm,leg}); bandage(p,"Bandage")
    assert(C.treat(p,nil)); step(p,2)
    p.movementInput,p.moving=true,true; seconds(p,4)
    assert(not C.status(p).active and C.status(p).message=="First aid stopped: you took over.",tostring(C.status(p).message))
    p.movementInput,p.moving=false,false
end
passed("one click sees to what was asked, says what is left, and ends")
do
    local p=survivor()
    begin(p)
    local state=C.stateFor(p)
    local coexist=require "SecondNature/Autopilot/Coexist"
    local actual,setting=coexist.finishReload,O.takeOver
    O.takeOver=function() return false end
    coexist.finishReload=function(who,owner,resume)
        assert(who==p and resume)
        owner.pausedReload=nil
        Q.add(T.action(who,"ISLoadBulletsInMagazine"))
        return true
    end
    state.pausedReload={at=T.now}
    Presence.touch(p,T.now-10000)
    assert(not C.takeOverBlocked(p,state,T.now),"fixture has no competing input or native work")
    state.aidOrigin={}
    assert(not C.handBackReload(p,state,T.now),"the survivor still owes their return walk")
    state.aidOrigin=nil
    state.loans={{aidReturn=true}}
    assert(not C.handBackReload(p,state,T.now),"medical supplies still need returning")
    state.loans={}
    Presence.touch(p,T.now)
    C.stop(p,"Stop Autopilot")
    p.movementInput=true
    seconds(p,7)
    assert(#queue(p)==0,"no reload over a player's movement")
    p.movementInput=false
    seconds(p,6)
    assert(#queue(p)==1 and queue(p)[1].Type=="ISLoadBulletsInMagazine",
        "stopping Autopilot returns the still-requested training after manual input settles")
    coexist.finishReload,O.takeOver=actual,setting
end
passed("stopped Autopilot hands a parked trainer back after manual work")

-- The safety ladder, end to end ----------------------------------------------------------------------------
-- Expected values are the plan's table (docs/research/plan.md 4.4) and the user's answer: log off by default
-- while away, on shared servers too; engaged for 3 seconds before a still survivor leaves; a countdown of 15
-- seconds for someone who may be there; a present player is never logged off.
do
    local okShelter,Shelter=pcall(require,"SecondNature/Autopilot/Shelter")
    if okShelter then Shelter.install() end
    -- The core banner, recorded: what the countdown shows (its drawing is tests/core/ui/banner.lua).
    local okBanner,Banner=true,{}
    package.loaded["SecondNature/Core/UI/Banner"]=Banner
    local Recovery=require "SecondNature/Autopilot/Recovery"
    local files,quits,who={},0,nil
    function getFileWriter(name)
        local parts={}
        return {write=function(_,text) parts[#parts+1]=text end,close=function() files[name]=table.concat(parts) end}
    end
    function getFileReader(name)
        local text=files[name]
        if not text then return nil end
        local lines={}
        for line in text:gmatch("[^\n]+") do lines[#lines+1]=line end
        local index=0
        return {readLine=function() index=index+1; return lines[index] end,close=function() end}
    end
    -- The game's Exit is Core.quit; with no player it would close the whole game, so the test says there is one.
    function getCore() return {quit=function() quits=quits+1 end} end
    function getPlayer() return who end
    local banner={}
    if okBanner then
        Banner.show=function(spec)
            if spec.kind=="countdown" then banner[#banner+1]={left=tonumber(spec.text:match("within (%d+) second")),fraction=spec.fraction} end
        end
        Banner.hide=function() banner.hidden=(banner.hidden or 0)+1 end
    end
    local function fresh(client)
        files,quits,banner={},0,{}
        sounds={}
        T.client=client or false
        local p=survivor(); who=p
        return p
    end
    local function say(p,text) return alerted(p,text) end
    local function mouse()
        local x=0
        function getMouseX() return x end
        function getMouseY() return 0 end
        return function() x=x+1 end
    end

    -- Away (AFK clicked), single player: a zombie in view keeps it still; close for 3 seconds, it leaves.
    do
        local p=fresh(false)
        begin(p); C.setAway(p,true); seconds(p,3)
        p.zombies=1; seconds(p,30)
        assert(quits==0 and C.status(p).active and C.status(p).phase=="recovery-paused","in view: keeps still, does not leave: "..C.status(p).message)
        p.chasing=1
        seconds(p,2)
        assert(quits==0,"two seconds engaged is not three")
        seconds(p,2)
        assert(quits==1,"three seconds engaged and nobody there: it leaves, once")
        assert(Recovery.rememberedJob(p)=="recovery","the job to carry on with is Autopilot")
        local Store=require "SecondNature/Core/Data/Store"
        local note=Store.load("autopilot/shelter")
        assert(note and note.why=="zombies came close" and note.doing=="looking after the survivor")
        assert(say(p,"Logging off now") and sounds[#sounds]=="ZombieSurprisedPlayer","sound and a card first")
        assert(Store.load("autopilot/rejoin")==nil,"single player has no server to wait for")
        seconds(p,30)
        assert(quits==1,"asked once")
    end
    -- On a server the same, and the auto-rejoin is told not to go back into it.
    do
        local p=fresh(true)
        begin(p); C.setAway(p,true); seconds(p,3)
        p.chasing,p.zombies=1,1; seconds(p,5)
        assert(quits==1,"a shared server too")
        local Store=require "SecondNature/Core/Data/Store"
        local rejoin=Store.load("autopilot/rejoin")
        assert(rejoin and rejoin.held=="danger","the rejoin is held")
        T.client=false
    end
    -- The player is here (the mouse moves): hands off and a sound, never a log-off.
    do
        local p=fresh(false)
        local move=mouse()
        begin(p)
        p.zombies=1
        for _=1,40 do move(); step(p,1) end
        assert(say(p,"Zombies are in view") and quits==0,"in view, present: it waits and says so once")
        p.chasing=1
        sounds={}
        for _=1,160 do move(); step(p,1) end
        assert(quits==0 and C.status(p).active,"present, chased for 40 seconds: no log-off")
        assert(say(p,"Zombies are close") and sounds[1]=="ZombieSurprisedPlayer","hands off, with sound")
        C.stop(p)
    end
    -- Unsure (no input for 12 seconds, no AFK click): a countdown first; a key in time and nothing drastic.
    do
        local p=fresh(false)
        begin(p); seconds(p,12)
        p.chasing=1
        seconds(p,5)
        assert(quits==0 and say(p,"press any key within 15 seconds"),"the countdown starts, with its alert")
        assert(okBanner and #banner>=1 and banner[1].left==15 and banner[#banner].left<15,"and its banner counts down from 15")
        seconds(p,5)
        assert(quits==0)
        -- (The game has one player at the keyboard: getNumActivePlayers says so, and Body.fromInput finds it.)
        function getNumActivePlayers() return 1 end
        if okShelter and Events.OnKeyPressed.callback then Events.OnKeyPressed.callback(30) end
        getNumActivePlayers=nil
        seconds(p,1)
        assert(not C.status(p).away and (banner.hidden or 0)>=1,"a key: someone is here, the banner goes")
        seconds(p,8)
        assert(quits==0,"nothing drastic while they are shown to be there")
        C.stop(p)
    end
    -- Unsure and no key: it leaves when the 15 seconds are up, not before.
    do
        local p=fresh(false)
        begin(p); seconds(p,12)
        p.chasing=1
        seconds(p,3)
        seconds(p,14)
        assert(quits==0,"14 of the 15 seconds")
        seconds(p,3)
        assert(quits==1,"no key: as if away")
    end
    -- Keep still only: never leaves.
    do
        local p=fresh(false)
        O.dangerAway=function() return "still" end
        begin(p); C.setAway(p,true); seconds(p,3)
        p.chasing,p.zombies=1,1; seconds(p,120)
        assert(quits==0 and C.status(p).active,"Keep still only")
        O.dangerAway=nil
        C.stop(p)
    end
    -- With the shipped 15 s away time: a chase 11 s after the last input shows the banner at 14 s; the away time
    -- passes a second later, and the countdown still runs its 15 seconds.
    do
        local p=fresh(false)
        local awayMs=O.awayMs
        O.awayMs=function() return 15000 end
        begin(p); seconds(p,11)
        p.chasing=1
        seconds(p,4)
        assert(say(p,"press any key within 15 seconds") and quits==0)
        seconds(p,13)
        assert(quits==0,"away since second 15, but the countdown has had only 13 of its 15 seconds")
        seconds(p,4)
        assert(quits==1,"and then it leaves")
        O.awayMs=awayMs
    end
    -- Danger easing below the rung ends the countdown; a later chase starts a fresh one.
    do
        local p=fresh(false)
        begin(p); seconds(p,12)
        p.chasing,p.zombies=1,1
        seconds(p,5)
        assert(banner[#banner])
        p.chasing=0
        seconds(p,2)
        assert((banner.hidden or 0)>=1,"zombies only in view: the banner goes")
        seconds(p,30)
        local shown=#banner
        p.chasing=1
        seconds(p,5)
        assert(quits==0 and #banner>shown and banner[#banner].left>=13,"a new chase, a new 15 seconds")
    end
    -- Typing in the chat box is someone being there, though the game withholds the key events.
    do
        local p=fresh(false)
        ISChat={focused=true}
        function getNumActivePlayers() return 1 end
        begin(p); seconds(p,30)
        p.chasing=1
        seconds(p,60)
        assert(quits==0 and not C.status(p).away,"typing: never away")
        ISChat=nil; getNumActivePlayers=nil
    end
    -- Split screen: the game's exit is for everyone, so nobody leaves while another local player is there.
    do
        local p=fresh(false)
        local other=T.playerNew()
        other.slot=1; T.player=p
        function getNumActivePlayers() return 2 end
        local realGet=getSpecificPlayer
        function getSpecificPlayer(i) if i==1 then return other end return realGet(i) end
        begin(p); C.setAway(p,true); seconds(p,3)
        Presence.touch(other,T.now)
        p.chasing=1; seconds(p,6)
        assert(quits==0,"the other player is here")
        seconds(p,25)
        Presence.pin(other,true)
        seconds(p,2)
        assert(quits==1,"nobody else is there: it leaves")
        getNumActivePlayers,getSpecificPlayer=nil,realGet
    end
    -- The note, the remembered job and the rejoin hold are written only once the game has taken the exit.
    do
        local p=fresh(true)
        local cooldown=true
        function isQuitCooldown() return cooldown end
        begin(p); C.setAway(p,true); seconds(p,3)
        p.chasing=1; seconds(p,6)
        local Store=require "SecondNature/Core/Data/Store"
        assert(quits==0 and Store.load("autopilot/shelter")==nil and Store.load("autopilot/rejoin")==nil,"refused: nothing recorded")
        cooldown=false
        seconds(p,2)
        assert(quits==1 and Store.load("autopilot/shelter") and Store.load("autopilot/rejoin").held=="danger","taken: recorded")
        isQuitCooldown=nil
        T.client=false
    end
end
passed("the safety ladder: away logs off after three seconds engaged, a server too, present never, unsure counts down, Keep still only never")
print("RECOVERY STEWARD PASS")
