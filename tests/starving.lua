-- A survivor who starves while Yoga and Meditation sit unused. Real Controller,
-- PracticeCare, BagPark and Interject over the contract harness's game doubles.
-- Every expected number comes from the game or Lifestyle (the user's measured
-- session: a rank 10 Yoga session lowers boredom by 48; Meditation starts at
-- boredom 30 or less; hunger relief needs Meditation rank 6; the moodle levels
-- 1 to 4 are the game's), never from Second Nature's own tables.
AutoMindfulContractHarnessOnly=true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
AutoMindfulContractHarnessOnly=nil

local T,C,Q=AutoMindfulTest,AutoMindfulTest.controller,ISTimedActionQueue
local Options=require "AutoMindful/Options"
local Facts=require "AutoMindful/WellnessFacts"
local Log=require "AutoMindful/Log"
local Presence=require "AutoMindful/Presence"
local SurvivalRoute=require "AutoMindful/SurvivalRoute"
local enabled=true
Options.practiceCare=function() return enabled end
local takeOverOn=true
Options.takeOver=function() return takeOverOn end
local betweenOn=true
Options.careBetween=function() return betweenOn end
function getModInfoByID(id) if id=="LifestyleHobbies" then return {getModVersion=function() return Facts.version end} end end
SandboxVars.Text={DividerMeditationNew=true}
SandboxVars.Yoga.KeepBags=nil
SandboxVars.Meditation.KeepBags=nil
Perks.Meditation="Meditation"

local passed=0
local function test(name,run) run(); passed=passed+1; print("PASS "..name) end
local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function step(p,ms) T.now=T.now+(ms or 1000); p.hours=p.hours+0.001; C.update(p) end
local function count(p,kind)
    local n=0; for _,k in ipairs(p.history) do if k==kind then n=n+1 end end
    return n
end
local function logged(p,pattern)
    for _,line in ipairs(Log.recent(p,400)) do if line:find(pattern) then return line end end
end

-- ------------------------------------------------------------ a body with bags
local function square(p,x,y)
    p.sqs=p.sqs or {}
    local key=x..","..y
    local sq=p.sqs[key] or ((x==0 and y==0) and p.inventory:getSourceGrid() or T.square(x,y,0))
    p.sqs[key]=sq
    if not sq.floor then
        sq.floor=T.container(x,y); sq.floor.floor=true; sq.floor.square=sq
        sq.floorContainer=sq.floor
        sq.worlds={}
        function sq:isFree() return not self.full end
        function sq:isBlockedTo() return false end
        function sq:isAdjacentTo(other) return math.abs(self.x-other:getX())<=1 and math.abs(self.y-other:getY())<=1 end
        function sq:getWorldObjects()
            local worlds=self.worlds
            return {size=function() return #worlds end,get=function(_,i) return worlds[i+1] end,
                contains=function(_,w) for _,o in ipairs(worlds) do if o==w then return true end end return false end}
        end
        T.loadSquare(p,sq)
    end
    return sq
end

local function bag(name,worn,off)
    local b=T.item("InventoryContainer",{name=name,inventory=T.container(),fullType="Base.Bag_"..name})
    function b:getEquippedWeight() return worn end
    function b:getUnequippedWeight() return off end
    function b:isEquipped() return false end
    return b
end

local function bagsOnFloor(p)
    local n=0
    for x=-1,1 do for y=-1,1 do n=n+#square(p,x,y).worlds end end
    return n
end
local function worn(p) return #p.worn end

-- The game rules the bags rest on: worn bags are in the main inventory list; taking
-- one off leaves it there; placing drops it onto a square; picking it up and wearing
-- it put it back.
local function rig(p)
    p.worn={}
    function p:getCurrentSquare() return self:getSquare() end
    function p:getWornItems()
        local list=self.worn
        return {size=function() return #list end,get=function(_,i)
            local entry=list[i+1]
            return {getItem=function() return entry.item end,getLocation=function() return entry.slot end}
        end}
    end
    function p:isUnlimitedCarry() return false end
    function p:getMaxWeight() return 10 end
    p.inventory.getCapacityWeight=function() return p.carried end
    p.inventory.getMaxWeight=function() return 10 end
    p.inventory.getEffectiveCapacity=function() return 1000 end
    ISTransferAction={GetDropItemOffset=function() return 0.5,0.5,0 end}
    ISUnequipAction={new=function(_,pl,item)
        return T.action(pl,"unequip",function()
            for index,entry in ipairs(pl.worn) do if entry.item==item then table.remove(pl.worn,index); break end end
        end)
    end}
    ISWearClothing={new=function(_,pl,item)
        local slot
        for _,entry in ipairs(pl.bagSlots) do if entry.item==item then slot=entry.slot end end
        return T.action(pl,"wear",function() pl.worn[#pl.worn+1]={item=item,slot=slot} end)
    end}
    ISDropWorldItemAction={new=function(_,pl,item,sq)
        local action=T.action(pl,"ISDropWorldItemAction",function()
            T.remove(pl.inventory,item)
            local world={getItem=function() return item end,getSquare=function() return sq end}
            item.world=world
            sq.worlds[#sq.worlds+1]=world
        end)
        function action:isValid() return not sq.full and pl.inventory:getItemById(item:getID())~=nil end
        return action
    end}
    ISGrabItemAction={new=function(_,pl,world)
        return T.action(pl,"grab",function()
            local sq=world:getSquare()
            for index,o in ipairs(sq.worlds) do if o==world then table.remove(sq.worlds,index); break end end
            local item=world:getItem()
            item.world=nil
            T.add(pl.inventory,item)
        end)
    end}
    -- Lifestyle's own Yoga: takes every worn bag off, then a session lowers boredom by
    -- 48 (a rank 10 session, measured); each pose 5.
    ZenWellnessContextMenu.Options.Yoga.onAction=function(_,_,pl)
        for index=#pl.worn,1,-1 do table.remove(pl.worn,index) end
        ISTimedActionQueue.add(T.action(pl,"Yoga",function()
            pl.values.BOREDOM=math.max(0,pl.values.BOREDOM-48)
        end))
    end
end

local function survivor(opts)
    opts=opts or {}
    local p=T.playerNew()
    p.sitting,p.meditation,p.yoga=false,opts.meditation or 10,{10,0,100}
    p.values.HUNGER,p.hungerMoodle,p.values.BOREDOM=opts.hunger or .4,opts.level or 2,opts.boredom or 100
    p.nativeMeditationBoredomLimit=30
    p.data.AutoMindfulLastCompleted="meditation"
    p.health=100
    function p:getPrimaryHandItem() return nil end
    function p:getSecondaryHandItem() return nil end
    function p:getBodyDamage()
        return {getOverallBodyHealth=function() return 100 end,getNumPartsBleeding=function() return 0 end}
    end
    rig(p)
    for x=-1,1 do for y=-1,1 do square(p,x,y) end end
    if opts.bags then
        -- A heavy pack (3.75 on the back, 23 off it) and a light bag (1, 2): carrying both
        -- off the body is 6.15-3.75+23-1+2 = 26.4 against 12.5 (the Heavy Load moodle's
        -- second tier at 1.25 x 10), the pack alone set down leaves 3.4.
        local pack,light=bag("pack",3.75,23),bag("light",1,2)
        p.bagSlots={{item=pack,slot="Back"},{item=light,slot="FannyPackFront"}}
        T.add(p.inventory,pack); T.add(p.inventory,light)
        p.worn={{item=pack,slot="Back"},{item=light,slot="FannyPackFront"}}
        p.carried=6.15
        p.pack,p.light=pack,light
    end
    local ok,reason=C.start(p,"recovery",false)
    assert(ok,reason)
    return p
end

-- Performs what is at the head like the game would, except what the test steers.
local function drive(p,limit,stopWhen,hold)
    for _=1,limit or 200 do
        step(p)
        if stopWhen and stopWhen() then return true end
        local action=head(p)
        if action and not (hold and hold(action)) and action:isValid() then action:perform() end
        assert(C.status(p).active,C.status(p).message)
    end
    return stopWhen==nil
end

-- ------------------------------------------------------------------- the story
test("bags worn, boredom 100, hunger moodle 2, no food, Meditation 10: Yoga parks the fewest bags, boredom falls under 30, Meditation follows, the bags go back on with Autopilot active",function()
    local p=survivor({bags=true})
    local sessions,parkedFewest,wornDuringYoga=0,false,nil
    local meditation
    assert(drive(p,300,function()
        local action=head(p)
        if action and action.Type=="Yoga" and not action.seen then
            action.seen=true; sessions=sessions+1
            -- The pack is on the floor, the light bag left with the survivor (Lifestyle takes it off).
            parkedFewest=bagsOnFloor(p)==1 and p.pack.container==nil
            wornDuringYoga=worn(p)
        end
        if action and action.Type=="Meditation" then meditation=action; return true end
    end))
    assert(sessions==2,"boredom 100 -48 -48 is under 30 after two sessions, got "..sessions)
    assert(parkedFewest,"only the pack is set down, not both bags")
    assert(p.values.BOREDOM==4 and p.values.HUNGER==.4)
    assert(count(p,"ISDropWorldItemAction")==1,"one bag placed")
    assert(worn(p)==0 and bagsOnFloor(p)==1,"bags stay off while the care practice is not over")
    -- Meditation confirmed by the game's own hunger drop; the practice then ends.
    p.data.LSMoodles.MindfulState.Value=.4
    step(p)
    p.values.HUNGER=.3
    step(p)
    assert(C.status(p).active,"Autopilot stays on")
    -- No practice, quiet queue: every bag goes back on.
    drive(p,120,function() return worn(p)==2 and bagsOnFloor(p)==0 end)
    assert(worn(p)==2 and bagsOnFloor(p)==0,"both bags worn again: "..worn(p).." worn, "..bagsOnFloor(p).." on the floor")
    assert(C.status(p).active and C.status(p).mode=="recovery")
    assert(count(p,"Yoga")==2 and count(p,"Meditation")==1)
    assert(p.calories==2000 and count(p,"eat")==0,"practice never counts as eating")
    C.stop(p)
end)

test("the relief line logs the combined readiness: native gate and bag plan",function()
    local p=survivor({bags=true})
    drive(p,40,function() return head(p) and head(p).Type=="Yoga" end)
    local line=logged(p,"relief")
    assert(line and line:find("yogaReady=true",1,true) and line:find("yogaNative=true",1,true),tostring(line))
    C.stop(p)
end)

test("with the bag worn and no way to set the pack down, the optional practice does not start and Autopilot carries on",function()
    local p=survivor({bags=true})
    for x=-1,1 do for y=-1,1 do square(p,x,y).full=true end end
    p.inventory:getSourceGrid().full=true
    for _=1,40 do step(p); local a=head(p); if a then a:perform() end end
    assert(count(p,"Yoga")==0 and count(p,"ISDropWorldItemAction")==0 and worn(p)==2,count(p,"Yoga").." "..count(p,"ISDropWorldItemAction").." "..worn(p).." "..C.status(p).message)
    assert(C.status(p).active,C.status(p).message)
    C.stop(p)
end)

test("a training job's own bags still come back on when the job ends",function()
    local p=T.playerNew()
    p.sitting,p.meditation,p.yoga=false,0,{0,0,100}
    p.values.BOREDOM=0
    function p:getPrimaryHandItem() return nil end
    function p:getSecondaryHandItem() return nil end
    rig(p)
    for x=-1,1 do for y=-1,1 do square(p,x,y) end end
    local pack,light=bag("pack",3.75,23),bag("light",1,2)
    p.bagSlots={{item=pack,slot="Back"},{item=light,slot="FannyPackFront"}}
    T.add(p.inventory,pack); T.add(p.inventory,light)
    p.worn={{item=pack,slot="Back"},{item=light,slot="FannyPackFront"}}
    p.carried=6.15
    assert(C.start(p,"yoga",false))
    local state=C.stateFor(p)
    local yoga
    for _=1,60 do
        step(p)
        local a=head(p)
        if a and a.Type=="Yoga" then yoga=a; break end
        if a then a:perform() end
    end
    assert(yoga and bagsOnFloor(p)==1 and state.bagPark and not state.bagPark.care,"the job's receipt is the job's")
    -- Between two sessions of the job the bags stay off, however long it takes.
    yoga:perform()
    for _=1,40 do
        step(p,5000)
        local a=head(p)
        if a and a.Type=="Yoga" then break end
        if a then a:perform() end
        assert(not state.bagPark or not state.bagPark.restoring or not C.status(p).active,"no restoring mid-job")
    end
    C.stop(p)
    for _=1,80 do
        step(p)
        local a=head(p)
        if a then a:perform() end
        if worn(p)==2 and bagsOnFloor(p)==0 then break end
    end
    assert(worn(p)==2 and bagsOnFloor(p)==0,"the job's end puts every bag back on")
end)

-- ----------------------------------------------- Yoga and Meditation as first-class relief
local function plain(opts)
    local p=survivor(opts)
    p.sitting=true
    return p
end
local function firstAction(p,kinds,limit)
    for _=1,limit or 60 do
        step(p)
        local a=head(p)
        if a then
            if kinds[a.Type] then return a end
            if a.Type~="stand" then return nil,a.Type end
            a:perform()
        end
    end
end
test("hunger moodle 1, no food, Meditation rank 6, boredom low: Meditation at the first tier",function()
    local p=plain({meditation=6,hunger=.2,level=1,boredom=5})
    local a=firstAction(p,{Meditation=true})
    assert(a and a.Type=="Meditation","Meditation at the first hunger moodle, got "..tostring(C.status(p).message))
    C.stop(p)
end)
test("hunger moodle 1, Meditation rank 5: Lifestyle gives no hunger relief, so no Meditation for it",function()
    local p=plain({meditation=5,hunger=.2,level=1,boredom=5})
    assert(not firstAction(p,{Meditation=true},30) and count(p,"Meditation")==0)
    C.stop(p)
end)
test("hunger moodle 1 and food at hand: the food comes first, Meditation not at all",function()
    local p=plain({meditation=10,hunger=.2,level=1,boredom=5})
    T.add(p.inventory,T.item("Food"))
    local a=firstAction(p,{eat=true,Meditation=true})
    assert(a and a.Type=="eat" and count(p,"Meditation")==0)
    C.stop(p)
end)
test("boredom with no book: Yoga at once; with a book: the book first",function()
    local p=plain({meditation=0,hunger=.05,level=0,boredom=40})
    local a=firstAction(p,{Yoga=true})
    assert(a and a.Type=="Yoga","Yoga relieves boredom with no book: "..tostring(C.status(p).message))
    C.stop(p)
    p=plain({meditation=0,hunger=.05,level=0,boredom=40})
    T.add(p.inventory,T.item("Literature",{boredom=-25,data={literatureTitle="StarvingFixture"}}))
    a=firstAction(p,{read=true,Yoga=true})
    assert(a and a.Type=="read" and count(p,"Yoga")==0,"a book is the real remedy")
    C.stop(p)
end)
test("the hunger bridge is bounded: a Yoga session that lowers no boredom is the last",function()
    local p=survivor({})
    ZenWellnessContextMenu.Options.Yoga.onAction=function(_,_,pl)
        ISTimedActionQueue.add(T.action(pl,"Yoga",function() end)) -- the pose sequence failed: boredom unchanged
    end
    -- (Ordinary boredom relief keeps its own two-minute spacing; the bridge itself is what is bounded.)
    drive(p,100)
    assert(count(p,"Yoga")==1,"one session, then no repeat: "..count(p,"Yoga"))
    assert(C.stateFor(p).hungerBridge.stalled==true and C.stateFor(p).hungerBridge.sessions==1)
    assert(C.status(p).active)
    C.stop(p)
end)
test("a book at hand comes before the hunger bridge's Yoga",function()
    local p=survivor({})
    T.add(p.inventory,T.item("Literature",{boredom=-80,data={literatureTitle="BridgeFixture"}}))
    local a=firstAction(p,{read=true,Yoga=true})
    assert(a and a.Type=="read" and count(p,"Yoga")==0)
    C.stop(p)
end)

-- ----------------------------------------------------- food back-off and set-aside
local function trip(key) return {kind="food",target={unknown=true,key=key,container={}}} end
test("from the third food moodle the wait is capped near a minute; below it keeps doubling",function()
    for _,case in ipairs({{level=3,cooling61=false},{level=2,cooling61=true}}) do
        local p=survivor({level=case.level,hunger=.6,bags=nil})
        local state=C.stateFor(p)
        local t0=T.now
        for _,key in ipairs({"A","B","C","D"}) do C.noteBlindTrip(p,state,trip(key),t0) end
        assert(C.scoutCooling(p,state,"food",t0+30000),"cooling within the half minute")
        assert(C.scoutCooling(p,state,"food",t0+61000)==case.cooling61,"level "..case.level)
        assert(not C.scoutCooling(p,state,"food",t0+130000),"never past two minutes here")
        C.stop(p)
    end
end)
test("a container that ends unconfirmed twice in a row is set aside for a while, not counted as a blind trip",function()
    local p=survivor({level=2,hunger=.5})
    local state=C.stateFor(p)
    local t0=T.now
    C.noteBlindTrip(p,state,trip("A"),t0)
    C.noteBlindTrip(p,state,trip("A"),t0+1000)
    assert(state.scoutBackoff.food.count==1,"the second is not another blind trip")
    local record=state.travelRejected and state.travelRejected["A"]
    assert(record and record.sources,"A is set aside")
    for _,source in pairs(record.sources) do
        assert(source.asideUntil and source.asideUntil>=t0+1000+299000)
    end
    -- Other containers are still tried: two more, different ones, bring the wait only at three.
    C.noteBlindTrip(p,state,trip("B"),t0+2000)
    assert(state.scoutBackoff.food.count==2 and not C.scoutCooling(p,state,"food",t0+3000))
    C.stop(p)
end)
test("the set-aside holds against a later failure's shorter wait, and ends",function()
    local rejections,target={},{key="X",container={}}
    local now=1000000
    SurvivalRoute.aside(rejections,target,now,300000)
    SurvivalRoute.reject(rejections,target,"food",now+1000)
    assert(SurvivalRoute.blocked(rejections,"X",target,nil,now+200000),"still aside after 200 s")
    assert(not SurvivalRoute.blocked(rejections,"X",target,nil,now+1000+301000+900000),"and it ends")
end)

-- ------------------------------------------------------------- taking over
-- Somebody else's long job keeps the queue busy; food waits in a crate next to the survivor.
Options.searchNearby=function() return true end
local function busy(level,waiting)
    local p=survivor({level=level,hunger=level>=4 and .95 or .6,boredom=0,meditation=0})
    p.sitting=true
    local crate=T.container(1,0)
    T.add(crate,T.item("Food"))
    p.available={crate}
    local foreign=T.action(p,"chop")
    ISTimedActionQueue.add(foreign)
    local waits={}
    for index=1,waiting or 0 do
        local w=T.action(p,"chop"..index)
        ISTimedActionQueue.add(w); waits[#waits+1]=w
    end
    return p,foreign,waits
end
local function settleIn(p,seconds,ms)
    for _=1,seconds do step(p,ms or 1000) end
end
local function care(p) return count(p,"ISInventoryTransferAction")+count(p,"eat") end
local function present(p) Presence.touch(p,T.now) end
local function away(p) T.now=T.now+Options.awayMs()+1000; Presence.pin(p,nil) end

test("away at the third moodle: the foreign queue is cleared and normal care runs",function()
    local p,foreign,waits=busy(3,2)
    settleIn(p,3); present(p)
    away(p)
    settleIn(p,6)
    assert(foreign.stopped,"the running action was cleared")
    assert(care(p)>0,"care ran after the takeover: "..C.status(p).message)
    assert(logged(p,"takeover") and logged(p,"reason=away%-severe"),"logged with its reason")
    C.stop(p)
end)
test("I am going AFK counts as away",function()
    local p,foreign=busy(3,0)
    settleIn(p,3)
    Presence.pin(p,true)
    settleIn(p,6)
    assert(foreign.stopped and care(p)>0)
    C.stop(p)
end)
test("present at the third moodle with nothing carried: nothing is interrupted",function()
    local p,foreign,waits=busy(3,2)
    for _=1,20 do present(p); step(p,3000) end
    assert(not foreign.stopped and not waits[1].cancelled and care(p)==0)
    C.stop(p)
end)
test("present at Critical: the running action finishes, what waits behind it is dropped, then care runs",function()
    local p,foreign,waits=busy(4,2)
    for _=1,6 do present(p); step(p,1000) end
    assert(not foreign.stopped,"the running action is left to finish")
    assert(waits[1].cancelled and waits[2].cancelled,"the queue behind it is dropped")
    assert(logged(p,"reason=critical%-present"))
    assert(care(p)==0,"not before the current action is done")
    foreign:perform()
    settleIn(p,8)
    assert(care(p)>0,"care followed: "..C.status(p).message)
    C.stop(p)
end)
test("never while the player is moving, aiming or attacking",function()
    for _,what in ipairs({"movementInput","aiming","attacking"}) do
        local p,foreign,waits=busy(4,1)
        p[what]=true
        away(p)
        settleIn(p,8)
        assert(not foreign.stopped and not waits[1].cancelled and care(p)==0,what)
        C.stop(p)
    end
end)
test("Take over for severe needs off: today's behaviour, nothing taken over",function()
    takeOverOn=false
    for _,level in ipairs({3,4}) do
        local p,foreign,waits=busy(level,1)
        away(p)
        settleIn(p,8)
        assert(not foreign.stopped and not waits[1].cancelled and care(p)==0,"level "..level)
        C.stop(p)
    end
    takeOverOn=true
end)
test("a second moodle is not severe, away or not",function()
    local p,foreign=busy(2,1)
    away(p)
    settleIn(p,8)
    assert(not foreign.stopped and care(p)==0)
    C.stop(p)
end)

print("STARVING PASS "..passed.." cases (explicit game-boundary doubles)")
