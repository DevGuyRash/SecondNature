-- A survivor who starves while Yoga and Meditation sit unused. Real Controller,
-- PracticeCare, BagPark and Interject over the contract harness's game doubles.
-- Every expected number comes from the game or Lifestyle (the user's measured
-- session: a rank 10 Yoga session lowers boredom by 48; Meditation starts at
-- boredom 30 or less; hunger relief needs Meditation rank 6; the moodle levels
-- 1 to 4 are the game's), never from Second Nature's own tables.
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil

local T,C,Q=SecondNatureTest,SecondNatureTest.controller,ISTimedActionQueue
local Options=require "SecondNature/Autopilot/Options"
local Facts=require "SecondNature/Autopilot/WellnessFacts"
local log=require("SecondNature/Core/Runtime/Log").module("autopilot")
local Presence = SecondNatureTest.presence
local SurvivalRoute=require "SecondNature/Autopilot/SurvivalRoute"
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
CharacterStat.UNHAPPINESS="UNHAPPINESS"

local passed=0
local function test(name,run) run(); passed=passed+1; print("PASS "..name) end
local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function step(p,ms) T.now=T.now+(ms or 1000); p.hours=p.hours+0.001; C.update(p) end
local function count(p,kind)
    local n=0; for _,k in ipairs(p.history) do if k==kind then n=n+1 end end
    return n
end
local function logged(p,pattern)
    for _,line in ipairs(log:recent(400,nil,p)) do if line:find(pattern) then return line end end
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
    p.data.SecondNatureLastCompleted="meditation"
    p.health=100
    function p:getPrimaryHandItem() return nil end
    function p:getSecondaryHandItem() return nil end
    function p:getBodyDamage()
        return {getOverallBodyHealth=function() return 100 end,getNumPartsBleeding=function() return p.bleeding or 0 end}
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
local function trip(key,kind) return {kind=kind or "food",target={unknown=true,key=key,container={}}} end
test("from the third food or thirst moodle the wait is capped near a minute; below it keeps doubling",function()
    for _,kind in ipairs({"food","water"}) do
        for _,case in ipairs({{level=3,cooling61=false},{level=2,cooling61=true}}) do
            local p=survivor({level=kind=="food" and case.level or 0,hunger=.6,bags=nil})
            if kind=="water" then p.thirstMoodle=case.level; p.values.THIRST=.6 end
            local state=C.stateFor(p)
            local t0=T.now
            for _,key in ipairs({"A","B","C","D"}) do C.noteBlindTrip(p,state,trip(key,kind),t0) end
            assert(C.scoutCooling(p,state,kind,t0+30000),kind.." cooling within the half minute")
            assert(C.scoutCooling(p,state,kind,t0+61000)==case.cooling61,kind.." level "..case.level)
            assert(not C.scoutCooling(p,state,kind,t0+130000),"never past two minutes here")
            C.stop(p)
        end
    end
end)
test("a container that ends unconfirmed twice in a row is set aside for a while, and is not counted twice",function()
    local p=survivor({level=2,hunger=.5})
    local state=C.stateFor(p)
    local t0=T.now
    C.noteBlindTrip(p,state,trip("A"),t0)
    C.noteBlindTrip(p,state,trip("A"),t0+1000)
    local record=state.travelRejected and state.travelRejected["A"]
    assert(record and record.sources,"A is set aside")
    for _,source in pairs(record.sources) do
        assert(source.asideUntil and source.asideUntil>=t0+1000+299000)
    end
    -- The back-off counts distinct containers tried (the user's words: "a rejected target does
    -- not count again"): A twice, or again later, is one container and starts no wait.
    local rec=state.scoutBackoff.food
    assert(rec.count==1 and not rec.nextAt,"A is one container, tried twice: "..tostring(rec.count))
    assert(not C.scoutCooling(p,state,"food",t0+30000),"one container never starts the wait")
    C.noteBlindTrip(p,state,trip("A"),t0+70000)
    C.noteBlindTrip(p,state,trip("A"),t0+140000)
    assert(rec.count==1 and not C.scoutCooling(p,state,"food",t0+150000),"a repeat is not one more")
    -- Three different containers are what start it.
    C.noteBlindTrip(p,state,trip("B"),t0+150000)
    assert(rec.count==2 and not C.scoutCooling(p,state,"food",t0+151000))
    C.noteBlindTrip(p,state,trip("C"),t0+152000)
    assert(rec.count==3 and rec.nextAt==t0+152000+60000 and C.scoutCooling(p,state,"food",t0+160000))
    -- A trip with no container key never reads a missing streak, and counts as one more.
    C.noteBlindTrip(p,state,{kind="food",target={unknown=true}},t0+170000)
    assert(rec.count==4)
    -- A step of the walk through the place's rooms is not a blind look.
    C.noteBlindTrip(p,state,{kind="food",target={unknown=true,explore={},key="unknown:explore:x"}},t0+171000)
    assert(rec.count==4,"exploring is not a blind container trip")
    C.stop(p)
end)
test("the set-aside holds against a later failure's shorter wait, and ends",function()
    local rejections,target={},{key="X",container={}}
    local now=1000000
    target.routeLayout="layout-1"
    SurvivalRoute.reject(rejections,target,"food",now)
    SurvivalRoute.aside(rejections,target,now,300000)
    SurvivalRoute.reject(rejections,target,"food",now+1000)
    assert(SurvivalRoute.blocked(rejections,"X",target,"layout-1",now+200000),"still aside after 200 s")
    assert(not SurvivalRoute.blocked(rejections,"X",target,"layout-1",now+301000),"it ends, whatever the unchanged layout once said")
end)

-- ------------------------------------------------------------- taking over
-- Somebody else's long job keeps the queue busy; food waits in a crate next to the survivor.
Options.searchNearby=function() return true end
-- How many takeovers this job has made (the job's own count: the log window rolls).
local function takeoverLines(p)
    local state=C.stateFor(p)
    return state and state.tally and state.tally.takeovers or 0
end
local function busy(level,waiting,options)
    options=options or {}
    local p=survivor({level=level,hunger=level>=4 and .95 or .6,boredom=options.boredom or 0,meditation=options.meditation or 0,bags=options.bags})
    p.sitting=true
    local crate=T.container(1,0)
    if options.crate~=false then T.add(crate,T.item("Food")); p.available={crate} end
    p.takeoverBase=takeoverLines(p)
    local foreign=T.action(p,options.head or "chop")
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
test("present at Critical: nothing queued is dropped, since nothing says whether the player or a mod queued it",function()
    local p,foreign,waits=busy(4,2)
    for _=1,60 do present(p); step(p,1000) end
    assert(not foreign.stopped and not waits[1].cancelled and not waits[2].cancelled,"the queue stands")
    assert(takeoverLines(p)==p.takeoverBase and care(p)==0)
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
test("Autopilot interrupts work for food at the second moodle once the player is away",function()
    local p,foreign=busy(2,1)
    present(p)
    away(p)
    settleIn(p,8)
    assert(foreign.stopped and care(p)>0,C.status(p).message)
    C.stop(p)
end)

-- ------------------------------------------------- review findings: takeover needs a plan
test("away at the third moodle with no food anywhere: a re-queuing foreign loop is left alone",function()
    local p,foreign=busy(3,0,{crate=false})
    settleIn(p,3)
    away(p)
    local stopped=0
    for _=1,60 do
        step(p,1000)
        local head=head(p)
        if not head then ISTimedActionQueue.add(T.action(p,"chop")) end -- AutoAll queues the next one
        if foreign.stopped then stopped=stopped+1 end
    end
    assert(stopped==0 and takeoverLines(p)==p.takeoverBase,"nothing to do instead, so nothing is cleared")
    assert((C.stateFor(p).tally.takeovers or 0)==0)
    C.stop(p)
end)

test("the player's own Eat behind a transfer is never dropped or cleared, away or at Critical",function()
    for _,case in ipairs({"critical","away"}) do
        local p,foreign=busy(case=="critical" and 4 or 3,0)
        local transfer,eat=T.action(p,"ISInventoryTransferAction"),T.action(p,"eat")
        ISTimedActionQueue.add(transfer); ISTimedActionQueue.add(eat)
        if case=="away" then away(p) end
        for _=1,8 do if case=="critical" then present(p) end; step(p,1000) end
        assert(not foreign.stopped and not transfer.cancelled and not eat.cancelled,case)
        assert(takeoverLines(p)==p.takeoverBase)
        C.stop(p)
    end
end)

test("a takeover that cancels nothing is not a takeover",function()
    local p,foreign=busy(4,0)
    for _=1,6 do present(p); step(p,1000) end
    assert(not foreign.stopped and takeoverLines(p)==p.takeoverBase and (C.stateFor(p).tally.takeovers or 0)==0)
    C.stop(p)
end)

test("a takeover that led to no care waits longer each time",function()
    local p,foreign=busy(3,0)
    local state=C.stateFor(p)
    state.takeOver=true
    present(p)
    away(p)
    local function attempt()
        local q=ISTimedActionQueue.getTimedActionQueue(p).queue
        if #q==0 then ISTimedActionQueue.add(T.action(p,"chop")) end
        return C.takeOver(p,state,ISTimedActionQueue.getTimedActionQueue(p).queue,T.now,false)
    end
    assert(attempt(),"first takeover")
    local first=state.takeOverWatch.waitMs
    T.now=T.now+first+1
    assert(attempt(),"after the wait, with no care done in between")
    assert(state.takeOverWatch.waitMs==first*2,"the wait doubles")
    T.now=T.now+first+1
    assert(not attempt(),"still waiting out the longer wait")
    C.stop(p)
end)

-- The game's "add after" and queue-actions action, as far as a bite between two actions needs.
local function queueMocks()
    ISTimedActionQueue.addAfter=function(headAction,action)
        local queue=ISTimedActionQueue.getTimedActionQueue(headAction.character).queue
        for index,entry in ipairs(queue) do
            if entry==headAction then table.insert(queue,index+1,action); action.character=headAction.character; return true end
        end
    end
    ISQueueActionsAction={new=function(_,pl,fn)
        local a=T.action(pl,"chooser")
        a.addActionsFunction=fn
        -- What the game's queue-actions action does: what is added meanwhile goes right after it.
        function a:beginAddingActions() self.mark=#ISTimedActionQueue.getTimedActionQueue(pl).queue end
        function a:endAddingActions()
            local queue=ISTimedActionQueue.getTimedActionQueue(pl).queue
            local added={}
            while #queue>self.mark do table.insert(added,1,table.remove(queue)) end
            local at
            for index,entry in ipairs(queue) do if entry==self then at=index end end
            for offset,entry in ipairs(added) do table.insert(queue,(at or 0)+offset,entry) end
            return #added>0
        end
        function a:forceComplete() self:perform() end
        return a
    end}
end
test("food in a carried bag or pocket goes first; takeover only once none is left to eat",function()
    queueMocks()
    local p,foreign,waits=busy(3,1)
    local snack=T.add(p.inventory,T.item("Food"))
    present(p)
    away(p)
    settleIn(p,6)
    assert(not foreign.stopped,"a carried snack is eaten after the running action, not by clearing the queue")
    assert(takeoverLines(p)==p.takeoverBase)
    local chooser
    for _,a in ipairs(ISTimedActionQueue.getTimedActionQueue(p).queue) do if a.Type=="chooser" then chooser=a end end
    assert(chooser,"the bite is placed right after the running action")
    -- The running action ends, the bite is taken, and nothing carried is left: now Autopilot goes for the crate.
    foreign:perform()
    for _=1,6 do
        local a=head(p)
        if not a or a==waits[1] then break end
        a:perform()
    end
    assert(head(p)==waits[1],"the bite was taken, then the loop goes on")
    assert(not snack.container,"the bite really ate the snack (the game's own eat action took it)")
    assert(p.values.HUNGER<.6 and p.hungerMoodle==3,"hunger fell but the moodle still reads severe")
    settleIn(p,25)
    assert(waits[1].stopped and care(p)>0 and takeoverLines(p)>p.takeoverBase,tostring(waits[1].stopped).." "..care(p).." "..takeoverLines(p).."/"..p.takeoverBase.." "..C.status(p).message)
    C.stop(p)
    ISTimedActionQueue.addAfter=nil
end)

test("an open menu and a book both yield to care once the player is away",function()
    local p,foreign=busy(3,1)
    p.contextOpen=true
    present(p)
    away(p)
    settleIn(p,8)
    assert(p.contextOpen and foreign.stopped and care(p)>0,"care started with the menu still open")
    C.stop(p)
    p,foreign=busy(3,1,{head="ISReadABook"})
    settleIn(p,3); present(p)
    for _=1,8 do present(p); step(p,1000) end
    assert(not foreign.stopped and takeoverLines(p)==p.takeoverBase,"present: the book is the player's")
    away(p)
    settleIn(p,8)
    assert(foreign.stopped and takeoverLines(p)>p.takeoverBase and care(p)>0,"away and severe: the book is stopped and care runs: "..C.status(p).message)
    C.stop(p)
end)

test("a controller or a split-screen player counts as present; only real silence is away",function()
    local pad=T.playerNew()
    pad.slot=1
    function pad:getJoypadBind() return 3 end
    local pressed=false
    getJoypadMovementAxisX=function() return 0 end
    getJoypadMovementAxisY=function() return 0 end
    getJoypadAimingAxisX=function() return 0 end
    getJoypadAimingAxisY=function() return 0 end
    -- The game's own pollable buttons (LuaManager.GlobalObject): RB here.
    isJoypadRBPressed=function(id) return pressed and id==3 end
    local now=1000000
    Presence.touch(pad,now)
    Presence.observe(pad,now)
    now=now+Options.awayMs()-1000
    pressed=true
    Presence.observe(pad,now)
    now=now+Options.awayMs()-1000
    pressed=false
    assert(not Presence.away(pad,now),"a button press three minutes ago, then silence, is not away yet")
    getJoypadMovementAxisX=function(id) return id==3 and 0.9 or 0 end
    Presence.observe(pad,now)
    assert(Presence.aloneMs(pad,now)==0,"a stick off centre is input")
    getJoypadMovementAxisX=function() return 0 end
    now=now+Options.awayMs()+1
    assert(Presence.away(pad,now),"real silence is away")
    getJoypadMovementAxisX,getJoypadMovementAxisY,getJoypadAimingAxisX,getJoypadAimingAxisY,isJoypadRBPressed=nil,nil,nil,nil,nil
end)

-- ---------------------------------------- review findings: bags and the places they lie
local function parkAndBridge()
    local p=survivor({bags=true})
    assert(drive(p,60,function() return count(p,"Yoga")>=1 and bagsOnFloor(p)==1 end))
    return p
end

test("bags set down are put back on after a reload with Autopilot active",function()
    local p=parkAndBridge()
    -- A bridge still waiting would keep them off; here the practice is over.
    C.stateFor(p).hungerBridge=nil
    p.values.BOREDOM=4
    local state=C.stateFor(p)
    state.bagPark=nil -- the game was reloaded: Lua state is gone, the save is not
    Events.OnPlayerUpdate.callback(p)
    assert(state.bagPark and not state.bagPark.restoring,"the receipt is read back")
    drive(p,120,function() return worn(p)==2 and bagsOnFloor(p)==0 end)
    assert(worn(p)==2 and bagsOnFloor(p)==0 and C.status(p).active,"worn "..worn(p).." floor "..bagsOnFloor(p))
    C.stop(p)
end)

test("a training job's bags are put back on when Autopilot takes the job over",function()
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
    for _=1,40 do
        step(p)
        local a=head(p)
        if a and a.Type=="Yoga" then break end
        if a then a:perform() end
    end
    assert(bagsOnFloor(p)==1 and C.stateFor(p).bagPark)
    assert(C.launch(p,"recovery",false))
    drive(p,200,function() return worn(p)==2 and bagsOnFloor(p)==0 end)
    assert(worn(p)==2 and bagsOnFloor(p)==0 and C.status(p).active and C.status(p).mode=="recovery","after the switch")
    C.stop(p)
end)

test("a trip never starts while care bags lie on the floor: they go back on first",function()
    local p=parkAndBridge()
    local shelf=T.container(6,0)
    T.add(shelf,T.item("Food")); p.available={shelf}
    local N=require "SecondNature/Autopilot/Nearby"
    local find=N.find
    getGameSpeed=getGameSpeed or function() return 1 end
    luautils=luautils or {}
    luautils.walkAdj=function(pl,sq) ISTimedActionQueue.add(T.action(pl,"ISWalkToTimedAction",function() pl.square=T.square(sq:getX()-1,sq:getY(),sq:getZ()) end)); return true end
    N.find=function(_,kind) if kind=="food" then return {square=shelf.square,key="6:0:0",container=shelf} end end
    local walked,onBack
    for _=1,80 do
        local before=#p.history
        step(p)
        for index=before+1,#p.history do
            local kind=tostring(p.history[index])
            if not walked and (kind:find("Walk") or kind:find("PathFind")) then walked=true; onBack=worn(p)==2 and bagsOnFloor(p)==0 end
        end
        local a=head(p)
        if a and a:isValid() then a:perform() end
        if walked then break end
    end
    N.find=find
    assert(walked,"the trip began")
    assert(onBack,"every bag was back on before the walk")
    C.stop(p)
end)

test("the bridge does not hold back real food: an unopened container in reach is looked into before Yoga",function()
    local p=survivor({level=1,hunger=.2,boredom=100})
    local N=require "SecondNature/Autopilot/Nearby"
    local find=N.find
    local crate=T.container(6,0)
    N.find=function(_,kind) if kind=="food" then return {unknown=true,square=crate:getSourceGrid(),key="unknown:6:0:0",container=crate} end end
    p.available={crate}
    for _=1,6 do step(p,1000); local a=head(p); if a then a:perform() end end
    N.find=find
    assert(count(p,"Yoga")==0,"Yoga waits for the look into the crate")
    C.stop(p)
end)

test("no floor space for the bags: the bridge is not chosen, nothing is recorded",function()
    local p=survivor({bags=true})
    for x=-1,1 do for y=-1,1 do square(p,x,y).full=true end end
    p.inventory:getSourceGrid().full=true
    for _=1,20 do step(p); local a=head(p); if a then a:perform() end end
    assert(count(p,"Yoga")==0 and C.stateFor(p).hungerBridge==nil and C.status(p).active)
    C.stop(p)
end)

-- ------------------------------------------------ third review: intake by behaviour, never by name
local ActionYield=require "SecondNature/Autopilot/ActionYield"
-- The queue the game's "Open and Eat" builds (tests/autopilot/stock_takeover.lua checks this shape against the
-- installed ISInventoryPaneContextMenu code): the item to the main inventory, a handcraft action that
-- carries the eat percentage, the item back where it came from. And a pill: ISTakePillAction.
local function openAndEat(p)
    local out={T.action(p,"ISInventoryTransferAction"),T.action(p,"ISHandcraftAction"),T.action(p,"ISInventoryTransferAction")}
    out[2].eatPercentage=0.5
    for _,a in ipairs(out) do ISTimedActionQueue.add(a) end
    return out
end
local function takePill(p)
    local out={T.action(p,"ISTakePillAction")}
    ISTimedActionQueue.add(out[1])
    return out
end
local function untouched(actions)
    for _,a in ipairs(actions) do assert(not a.cancelled and not a.stopped and not a.removes,tostring(a.Type).." is intact") end
end

test("intake is told by what an action is and carries: an eat percentage, a stock class, a marker, a name",function()
    local function chain(typeName)
        local base={Type=typeName}; base.__index=base
        local mod=setmetatable({Type="SomeModsOwnAction"},base); mod.__index=mod
        return setmetatable({},mod)
    end
    assert(ActionYield.intake({Type="ISHandcraftAction",eatPercentage=0.5}),"Open and Eat carries an eat percentage")
    assert(ActionYield.intake({Type="ISTakePillAction"}) and ActionYield.intake({Type="ISEatFoodAction"})
        and ActionYield.intake({Type="ISDrinkFluidAction"}))
    assert(ActionYield.intake(chain("ISEatFoodAction")) and ActionYield.intake(chain("ISTakePillAction"))
        and ActionYield.intake(chain("ISDrinkFluidAction")),"a mod's own subclass of the stock action is intake whatever it is named")
    assert(ActionYield.intake({secondNatureIntake=true,Type="anything"}),"our own bite")
    assert(not ActionYield.intake({Type="ISHandcraftAction",eatPercentage=0}) and not ActionYield.intake({Type="ISHandcraftAction"}),
        "a craft that eats nothing is not intake")
    for _,kind in ipairs({"ISInventoryTransferAction","ISWalkToTimedAction","ISChopTreeAction","ISReadABook","chop","ISEquipWeaponAction"}) do
        assert(not ActionYield.intake({Type=kind}),kind)
    end
    assert(not ActionYield.intake(chain("ISChopTreeAction")))
end)

test("the stock Open and Eat queue and a pill: never touched while present; away, a meal stuck behind stalled work is cleared with it and Autopilot eats instead",function()
    for _,shape in ipairs({"open-and-eat","pill"}) do
        -- Present at Critical: nothing in the queue is ours to drop.
        local p,foreign,waits=busy(4,1)
        local meal=shape=="pill" and takePill(p) or openAndEat(p)
        for _=1,90 do present(p); step(p,1000) end
        assert(not foreign.stopped and not waits[1].cancelled,shape.." present: the player's queue stands")
        untouched(meal)
        assert(takeoverLines(p)==p.takeoverBase)
        C.stop(p)
        -- Away at severe: not at first (the meal may be reached in time).
        p,foreign,waits=busy(3,1)
        meal=shape=="pill" and takePill(p) or openAndEat(p)
        settleIn(p,3); present(p); away(p)
        settleIn(p,3)
        assert(not foreign.stopped and not waits[1].cancelled,shape.." away: the meal gets its time first")
        untouched(meal)
        -- Past the bounded time the head has stalled: everything queued goes, the meal that never
        -- started with it (what it leans on cannot be told apart reliably), and Autopilot eats.
        settleIn(p,5)
        assert(foreign.stopped,shape.." the stalled head is stopped")
        local queue=ISTimedActionQueue.getTimedActionQueue(p).queue
        for _,a in ipairs(queue) do
            assert(a~=waits[1] and a~=meal[1] and a~=meal[2],shape.." nothing of the old queue is left: "..tostring(a.Type))
        end
        assert(logged(p,"intakeCleared=true") and logged(p,"reason=away%-severe"))
        for _=1,60 do
            step(p,1000)
            local a=head(p)
            if a and a:isValid() and not tostring(a.Type):find("chop",1,true) then a:perform() end
        end
        assert(care(p)>0,shape.." Autopilot fetched the food itself: "..C.status(p).message)
        C.stop(p)
    end
end)

test("a bite blocked behind a stalled running action: after a bounded time the queue is cleared and the food is eaten",function()
    queueMocks()
    local p,foreign,waits=busy(4,1,{crate=false})
    local snack=T.add(p.inventory,T.item("Food"))
    settleIn(p,3); present(p); away(p)
    local bite
    for _,a in ipairs(ISTimedActionQueue.getTimedActionQueue(p).queue) do if a.Type=="chooser" then bite=a end end
    assert(bite,"the bite waits right behind the running action")
    -- The running action never ends (a 300 s replay stayed at 0.95 before).
    for _=1,3 do step(p,1000) end
    assert(not foreign.stopped and p.values.HUNGER==.95,"a bounded time is allowed first")
    for _=1,200 do
        step(p,1000)
        local a=head(p)
        if a and a~=foreign and a.Type~="chop1" and a:isValid() then a:perform() end
    end
    assert(foreign.stopped,"the stalled head was cleared")
    assert(not bite.cancelled,"our own bite was kept: only the stalled head in front of it went")
    assert(not snack.container and count(p,"eat")>=1,"the snack was eaten")
    assert(p.values.HUNGER<.5,"hunger fell: "..p.values.HUNGER)
    assert(logged(p,"takeover"))
    C.stop(p)
    -- With the player present nothing is cleared, whatever the time: the queue may be theirs.
    p,foreign=busy(4,1,{crate=false})
    T.add(p.inventory,T.item("Food"))
    for _=1,300 do present(p); step(p,1000) end
    assert(not foreign.stopped and takeoverLines(p)==p.takeoverBase)
    C.stop(p)
    ISTimedActionQueue.addAfter=nil
end)

test("takeover is not for a replacement that cannot run: Practice Care off, no food, boredom too high to meditate",function()
    enabled=false
    local p,foreign=busy(3,1,{crate=false,boredom=100,meditation=10})
    settleIn(p,3); present(p); away(p)
    settleIn(p,60)
    assert(not foreign.stopped and takeoverLines(p)==p.takeoverBase and count(p,"Yoga")==0,"nothing cleared for a practice that is off: "..C.status(p).message)
    C.stop(p)
    -- Control: the same survivor with Practice Care on is taken over for Yoga, and Yoga starts.
    enabled=true
    p,foreign=busy(3,1,{crate=false,boredom=100,meditation=10})
    settleIn(p,3); present(p); away(p)
    for _=1,60 do
        step(p,1000)
        local a=head(p)
        if a and a.Type=="Yoga" then break end
        if a and a~=foreign and not tostring(a.Type):find("chop",1,true) then a:perform() end
    end
    assert(foreign.stopped and logged(p,"plan=practice") and count(p,"Yoga")==1,"on: cleared, then Yoga: "..C.status(p).message)
    C.stop(p)
end)

test("one admission for the bridge: takeover asks what the practice asks",function()
    local p=survivor({level=3,hunger=.6,boredom=100})
    local state=C.stateFor(p)
    local now=T.now
    assert(C.hungerBridgeable(p,state,now),"the bridge can run")
    enabled=false
    assert(not C.hungerBridgeable(p,state,now) and not C.bridgeOn(p,state,now) and C.practiceBlocked(state,now),"Practice Care off closes it")
    enabled=true
    state.excursion={}
    assert(C.practiceBlocked(state,now) and not C.hungerBridgeable(p,state,now),"a trip under way too")
    state.excursion=nil
    state.postureRetryAt=now+10000
    assert(not C.hungerBridgeable(p,state,now),"and a posture retry")
    state.postureRetryAt=nil
    C.stop(p)
end)

-- ------------------------------------------------ third review: the map, a window, a menu
local function withPanels(fn)
    local hadManager=UIManager~=nil
    UIManager=UIManager or {}
    local oldUI,oldModal,oldWorld=UIManager.getUI,UIManager.getModal,ISWorldMap_instance
    local panels={items={},modal=nil}
    UIManager.getUI=function() return T.list(panels.items) end
    UIManager.getModal=function() return panels.modal end
    ISWorldMap_instance=nil
    function panels:java(luaPanel)
        return {getTable=function() return luaPanel end,isVisible=function() return luaPanel.visible~=false end}
    end
    function panels:paper(slot)
        local panel={Type="ISMapWrapper",mapUI={playerNum=slot},visible=true,isCollapsed=false}
        function panel:isReallyVisible() return self.visible end
        self.items[#self.items+1]=self:java(panel)
        return panel
    end
    function panels:world(slot)
        local panel={Type="ISWorldMap",playerNum=slot,visible=true}
        function panel:isVisible() return self.visible end
        ISWorldMap_instance=panel
        self.items[#self.items+1]=self:java(panel)
        return panel
    end
    function panels:window(slot,kind)
        local panel={Type=kind,playerNum=slot,visible=true,isCollapsed=false}
        function panel:isReallyVisible() return self.visible end
        self.items[#self.items+1]=self:java(panel)
        return panel
    end
    function panels:dialog(slot)
        local panel={playerNum=slot}
        self.modal={isVisible=function() return true end,getTable=function() return panel end}
        return panel
    end
    local ok,reason=pcall(fn,panels)
    UIManager.getUI,UIManager.getModal,ISWorldMap_instance=oldUI,oldModal,oldWorld
    if not hadManager then UIManager=nil end
    assert(ok,reason)
end

test("ordinary Autopilot waits for map and menu input, then eats at 26% hunger with the panel still open",function()
    withPanels(function(panels)
        local oldAway,oldX,oldY=Options.awayMs,getMouseX,getMouseY
        Options.awayMs=function() return 15000 end
        local x=0
        getMouseX,getMouseY=function() return x end,function() return 0 end
        for _,what in ipairs({"world map","paper map","modal","context menu","ISCharacterInfoWindow","ISVehicleMechanics","entity subclass"}) do
            panels.items={}; panels.modal=nil; ISWorldMap_instance=nil
            local p,foreign,waits=busy(2,1,{boredom=80})
            p.values.HUNGER,p.values.UNHAPPINESS=.26,80
            local panel
            if what=="world map" then panel=panels:world(p:getPlayerNum())
            elseif what=="paper map" then panel=panels:paper(p:getPlayerNum())
            elseif what=="modal" then panel=panels:dialog(p:getPlayerNum())
            elseif what:sub(1,2)=="IS" then panel=panels:window(p:getPlayerNum(),what)
            elseif what=="entity subclass" then
                -- The game's derive: each class is the metatable of the next (ISBaseObject.lua), and a
                -- coffee machine opens ISEntityWindow's own subclass, named for itself.
                local base={Type="ISEntityWindow"}; base.__index=base
                local sub=setmetatable({Type="SomeMachineWindow"},base); sub.__index=sub
                panel=setmetatable({playerNum=p:getPlayerNum(),visible=true,isCollapsed=false},sub)
                function panel:isReallyVisible() return self.visible end
                panels.items[#panels.items+1]=panels:java(panel)
            else p.contextOpen=true end
            for _=1,20 do x=x+1; step(p,1000) end
            settleIn(p,14)
            assert(not C.status(p).away and not foreign.stopped,what.." still in use")
            step(p,1000)
            assert(C.status(p).away and foreign.stopped and care(p)>0,what.." after 15 seconds: "..C.status(p).message)
            assert(drive(p,15,function() return p.values.HUNGER<.26 end),"food eaten through "..what)
            C.stop(p)
        end
        Options.awayMs,getMouseX,getMouseY=oldAway,oldX,oldY
    end)
end)

test("with the work queue cancelled, ordinary Autopilot starts relief under an idle map and an active Auto All job",function()
    withPanels(function(panels)
        local oldAway,oldAuto=Options.awayMs,AutoAll
        Options.awayMs=function() return 15000 end
        local p=busy(2,1,{boredom=80,crate=false,meditation=10})
        p.values.HUNGER,p.values.UNHAPPINESS=.26,80
        AutoAll={tasks={[p:getPlayerNum()]={kind="exercise",active=true}}}
        panels:world(p:getPlayerNum())
        step(p)
        ISTimedActionQueue.clear(p)
        assert(not head(p),"work was cancelled")
        settleIn(p,14)
        assert(not head(p),"map is still in use")
        assert(drive(p,12,function() return p.values.BOREDOM<80 end),"relief completed while the map stayed open: "..C.status(p).message)
        assert(C.status(p).away and ISWorldMap_instance:isVisible(),"away without the AFK command")
        Options.awayMs,AutoAll=oldAway,oldAuto
        C.stop(p)
    end)
end)

test("AFK care finishes each step with a foreign waiter behind it",function()
    for _,route in ipairs({"Yoga","book","food"}) do
        local p=busy(route=="food" and 2 or 0,0,{boredom=80,crate=route=="food",meditation=10,bags=route=="Yoga"})
        p.values.HUNGER,p.values.UNHAPPINESS=route=="food" and .26 or 0,80
        local expected
        if route=="book" then
            local shelf=T.container(1,0)
            T.add(shelf,T.item("Literature",{boredom=-25,data={literatureTitle="QueueRefill"}}))
            p.available={shelf}
            expected={"ISInventoryTransferAction","read"}
        elseif route=="food" then expected={"ISInventoryTransferAction","eat"}
        else expected={"stand","unequip","ISDropWorldItemAction","Yoga"} end
        present(p); away(p)
        local waiter
        for _,kind in ipairs(expected) do
            assert(drive(p,30,function() return head(p) and head(p).Type==kind end,function() return true end),
                route.." did not reach "..kind)
            local action=head(p)
            waiter=T.action(p,"chopB")
            Q.add(waiter)
            step(p)
            assert(head(p)==action and not action.stopped and not waiter.cancelled,kind.." yielded to a waiter")
            action:perform()
        end
        assert(head(p)==waiter,"the waiting job gets the queue after care")
        if route=="food" then assert(p.values.HUNGER<.26,"the food must actually be eaten")
        else assert(p.values.BOREDOM==(route=="book" and 55 or 32),"the relief must actually lower boredom") end
        C.stop(p)
    end
end)

test("unhappiness alone keeps its Meditation until Lifestyle reports relief",function()
    local p,foreign=busy(0,0,{boredom=0,crate=false,meditation=10})
    p.values.HUNGER,p.values.UNHAPPINESS=0,80
    present(p); away(p)
    assert(drive(p,20,function() return head(p) and head(p).Type=="Meditation" end,function(a) return a==foreign end))
    local meditation=head(p)
    local waiter=T.action(p,"chopB")
    Q.add(waiter)
    step(p)
    assert(head(p)==meditation and not meditation.stopped)
    p.values.UNHAPPINESS=79
    step(p)
    assert(head(p)==waiter and not waiter.cancelled,"another job gets its turn after the native stat improves")
    C.stop(p)
end)

test("movement, fire, a queued meal or switching takeover off still interrupt relief Yoga",function()
    for _,reason in ipairs({"movement","fire","meal","setting"}) do
        local p,foreign=busy(0,0,{boredom=80,crate=false,meditation=10})
        p.values.HUNGER,p.values.UNHAPPINESS=0,80
        present(p); away(p)
        assert(drive(p,20,function() return head(p) and head(p).Type=="Yoga" end,function(a) return a==foreign end))
        local yoga=head(p)
        local waiter=T.action(p,reason=="meal" and "ISEatFoodAction" or "chopB")
        Q.add(waiter)
        if reason=="movement" then p.rawMovementInput=true
        elseif reason=="fire" then p.isOnFire=function() return true end
        elseif reason=="setting" then takeOverOn=false end
        step(p)
        takeOverOn=true
        assert(yoga.stopped and head(p)==waiter and not waiter.cancelled,reason.." left Yoga running")
        C.stop(p)
    end
end)

test("an unmatched native action survives both a takeover and its short hold",function()
    for _,situation in ipairs({"mismatch","extra","hold"}) do
        local p,foreign=busy(2,0)
        p.values.HUNGER=.26
        settleIn(p,3); present(p); away(p)
        local unknown={forceStop=function() error("stopped an unidentified native action") end}
        if situation=="extra" then p.nativeAdditional={unknown} else p.nativeHead=unknown end
        if situation=="hold" then C.stateFor(p).takeOverHold={at=T.now,clears=0} end
        step(p)
        assert(head(p)==foreign and not foreign.stopped and p:getCharacterActions():contains(unknown),situation)
        assert(takeoverLines(p)==p.takeoverBase and care(p)==0,"no takeover until stock identifies its head")
        p.nativeHead,p.nativeAdditional=foreign.action,nil
        assert(drive(p,20,function() return p.values.HUNGER<.26 end,function(a) return a==foreign end),
            "care resumes when only the matching action is running")
        C.stop(p)
    end
end)

test("Autopilot leaves treatment already under way alone even when the player is away",function()
    local p,treatment=busy(2,0,{head="ISApplyBandage"})
    treatment.bodyPart,treatment.otherPlayer={},p
    present(p); away(p); settleIn(p,12)
    assert(head(p)==treatment and not treatment.stopped and care(p)==0)
    C.stop(p)
end)

test("a started foreign walk yields to food when hands-off and stays with the player while movement input is held",function()
    local p,walk=busy(2,0,{head="ISWalkToTimedAction"})
    p.moving,p.rawMovementInput=true,true
    settleIn(p,20)
    assert(head(p)==walk and not walk.stopped,"manual walking retains control")
    p.rawMovementInput=false
    away(p)
    step(p)
    assert(walk.stopped and care(p)>0,"the queued walk was not fresh input: "..C.status(p).message)
    C.stop(p)
end)

test("critical thirst with no water leaves work alone when only boredom relief is available",function()
    local p,work=busy(0,0,{crate=false,boredom=80,meditation=0})
    p.values.HUNGER,p.values.THIRST,p.thirstMoodle=0,.95,4
    present(p); away(p); settleIn(p,12)
    assert(head(p)==work and not work.stopped,"ordinary relief cannot run while thirst is critical")
    C.stop(p)
end)

test("adding unrelated work behind Autopilot's running meal leaves the meal to finish",function()
    local p=survivor({hunger=.26,boredom=0,level=2})
    T.add(p.inventory,T.item("Food"))
    present(p); away(p)
    assert(drive(p,10,function() return head(p) and head(p).Type=="eat" end))
    local eat=head(p)
    local waiter=T.action(p,"chop")
    ISTimedActionQueue.add(waiter)
    step(p)
    assert(head(p)==eat and not eat.stopped,"meal in progress")
    eat:perform()
    assert(p.values.HUNGER<.26 and head(p)==waiter,"meal completed and the queued work got its turn")
    C.stop(p)
end)

-- ------------------------------------------------ third review: face buttons
test("a held controller face button is presence, for the first pad and every local player's pad",function()
    local old={getButtonCount=getButtonCount,JoypadButton=JoypadButton}
    local held={}
    getJoypadMovementAxisX=function() return 0 end
    getJoypadMovementAxisY=function() return 0 end
    getJoypadAimingAxisX=function() return 0 end
    getJoypadAimingAxisY=function() return 0 end
    getButtonCount=function(id) return 16 end
    -- What the game's own pad setup polls (JoyPadSetup.lua): JoypadButton.isButtonDown(pad, index).
    JoypadButton={isButtonDown=function(id,index) return held[id]==index end}
    local function pad(id,slot)
        local p=T.playerNew(); p.slot=slot
        function p:getJoypadBind() return id end
        return p
    end
    local first,second=pad(0,0),pad(3,1)
    local now=1000000
    for _,p in ipairs({first,second}) do Presence.touch(p,now); Presence.observe(p,now) end
    now=now+Options.awayMs()-1000
    held[3]=1 -- the second player's face button
    for _,p in ipairs({first,second}) do Presence.observe(p,now) end
    assert(Presence.aloneMs(second,now)==0,"the second player's face button counts")
    assert(Presence.aloneMs(first,now)==Options.awayMs()-1000,"and is nobody else's")
    held[3]=nil; held[0]=2
    Presence.observe(first,now+500)
    assert(Presence.aloneMs(first,now+500)==0,"the first pad's face button")
    held[0]=nil
    now=now+500+Options.awayMs()+1
    for _,p in ipairs({first,second}) do Presence.observe(p,now) end
    assert(Presence.away(first,now) and Presence.away(second,now),"released and silent: away")
    getJoypadMovementAxisX,getJoypadMovementAxisY,getJoypadAimingAxisX,getJoypadAimingAxisY=nil,nil,nil,nil
    getButtonCount,JoypadButton=old.getButtonCount,old.JoypadButton
end)

-- ------------------------------------------------ third review: a container nobody has opened
-- A crate six squares away whose contents show once the survivor stands next to it (what the game
-- does for an unlooked-into container); empty when food is false.
local Nearby=require "SecondNature/Autopilot/Nearby"
local function crateWorld(p,food)
    local crate=T.container(6,0)
    p.available={crate}
    local world={crate=crate,inspected=false}
    local refresh=p.lootPage.refreshBackpacks
    p.lootPage.refreshBackpacks=function()
        refresh()
        if not world.inspected and p:getSquare():canReachTo(crate.square) then
            world.inspected=true
            if food then T.add(crate,T.item("Food")) end
            p.nearby={crate}
        end
    end
    local find=Nearby.find
    Nearby.find=function(_,kind)
        if kind=="food" and not world.inspected then
            return {unknown=true,square=crate.square,key="unknown:6:0:0",container=crate}
        end
    end
    function world:close() Nearby.find=find end
    return world
end
local function walkStub()
    luautils=luautils or {}
    getGameSpeed=getGameSpeed or function() return 1 end
    ISWalkToTimedAction={new=function(_,pl,square)
        local action=T.action(pl,"ISWalkToTimedAction",function() pl.square=square end)
        action.location=square
        return action
    end}
    luautils.walkAdj=function(pl,sq)
        ISTimedActionQueue.add(ISWalkToTimedAction:new(pl,T.square(sq:getX()-1,sq:getY(),sq:getZ())))
        return true
    end
end
-- Performs what Autopilot queued (never the foreign work) and never the long Yoga.
local function perform(p,foreign,holdYoga)
    local a=head(p)
    if a and a~=foreign and not tostring(a.Type):find("chop",1,true) and not (holdYoga and a.Type=="Yoga") and a:isValid() then a:perform() end
end

test("takeover for a container nobody has opened: severe and away, nothing else possible, the queue is freed, the crate is inspected and its food eaten",function()
    walkStub()
    local p,foreign,waits=busy(3,1,{crate=false})
    local world=crateWorld(p,true)
    settleIn(p,3); present(p); away(p)
    for _=1,80 do step(p,1000); perform(p,foreign) end
    world:close()
    assert(foreign.stopped and logged(p,"plan=inspect"),"the queue was freed to look: "..C.status(p).message)
    assert(world.inspected,"the crate was inspected")
    assert(count(p,"eat")==1 and p.values.HUNGER<.6,"and its food eaten: "..count(p,"eat").." "..p.values.HUNGER)
    C.stop(p)
    -- Present: the same crate, the same need, and the queue is left alone (it may be the player's).
    p,foreign,waits=busy(4,1,{crate=false})
    world=crateWorld(p,true)
    for _=1,60 do present(p); step(p,1000) end
    world:close()
    assert(not foreign.stopped and not world.inspected and takeoverLines(p)==p.takeoverBase)
    C.stop(p)
end)

test("an unopened crate in reach comes before the bridge's Yoga: it is inspected and the food in it eaten, not a session of Yoga",function()
    walkStub()
    local p=survivor({level=1,hunger=.2,boredom=100})
    local world=crateWorld(p,true)
    local yogaBeforeMeal
    for _=1,80 do
        step(p,1000); perform(p,nil)
        if count(p,"eat")>0 then yogaBeforeMeal=count(p,"Yoga"); break end
    end
    world:close()
    assert(world.inspected,"the crate was looked into")
    assert(yogaBeforeMeal==0,"and no Yoga came before the meal: "..tostring(yogaBeforeMeal))
    assert(count(p,"eat")==1 and p.values.HUNGER<.2,"the food in it was eaten: "..count(p,"eat").." "..p.values.HUNGER)
    C.stop(p)
end)

-- ------------------------------------------------ third review: real food during the bridge
test("known food that turns up six squares away ends the bridge's Yoga: the survivor goes and eats",function()
    walkStub()
    local p=survivor({level=4,hunger=.95,boredom=100})
    local yoga
    for _=1,60 do
        step(p,1000)
        local a=head(p)
        if a and a.Type=="Yoga" then yoga=a; break end
        if a then a:perform() end
    end
    assert(yoga and C.stateFor(p).hungerBridge,"the bridge's Yoga is running (it can run 450 s)")
    -- Food becomes known, within reach of a walk.
    local crate=T.container(6,0)
    T.add(crate,T.item("Food"))
    p.available={crate}
    local find=Nearby.find
    Nearby.find=function(_,kind) if kind=="food" then return {square=crate.square,key="6:0:0",container=crate} end end
    for _=1,40 do
        step(p,1000)
        perform(p,nil,true)
        if count(p,"eat")>0 then break end
    end
    Nearby.find=find
    assert(yoga.stopped or yoga.cancelled or head(p)~=yoga,"Yoga did not keep running")
    assert(count(p,"eat")==1 and p.values.HUNGER<.95,"the survivor went and ate: "..C.status(p).message)
    C.stop(p)
end)

test("a crate looked into during the bridge that holds nothing does not end it: the bags go back on, the trip is made, the bridge resumes",function()
    walkStub()
    local p=survivor({bags=true,level=3,hunger=.6,boredom=100})
    -- The first session of the bridge.
    assert(drive(p,60,function() return count(p,"Yoga")>=1 and bagsOnFloor(p)==1 end))
    local state=C.stateFor(p)
    assert(state.hungerBridge and not state.hungerBridge.stalled)
    local world=crateWorld(p,false)
    local before=count(p,"Yoga")
    local wornBeforeWalk
    for _=1,200 do
        local n=#p.history
        step(p,1000)
        for index=n+1,#p.history do
            local kind=tostring(p.history[index])
            if wornBeforeWalk==nil and kind:find("Walk") then wornBeforeWalk=worn(p)==2 and bagsOnFloor(p)==0 end
        end
        perform(p,nil)
        if world.inspected and count(p,"Yoga")>before then break end
    end
    world:close()
    assert(world.inspected,"the crate was looked into")
    assert(wornBeforeWalk,"the bags were back on before the walk")
    assert(not state.hungerBridge.stalled,"looking into a container is no bridge failure")
    assert(count(p,"Yoga")>before,"the bridge resumed with another session: "..count(p,"Yoga"))
    drive(p,200,function() return count(p,"Meditation")>=1 end)
    assert(count(p,"Meditation")>=1,"and Meditation followed once boredom was low enough")
    C.stop(p)
end)

-- ------------------------------------------------ third review: other walks with bags parked
test("a first aid walk waits for the bags set down for a practice to go back on",function()
    walkStub()
    local FirstAid=require "SecondNature/Autopilot/FirstAid"
    local p=parkAndBridge()
    local state=C.stateFor(p)
    local saved={plan=FirstAid.plan,describe=FirstAid.describe,partName=FirstAid.partName,dressable=FirstAid.dressable}
    local shelf=T.container(6,0)
    local bandage=T.add(shelf,T.item("Bandage"))
    local step_={kind="walk",square=shelf.square,urgent=true,part="hand",entry={item=bandage}}
    FirstAid.plan=function() return step_ end
    FirstAid.describe=function() return "Going for a bandage." end
    FirstAid.partName=function() return "hand" end
    p.getBodyDamage=function()
        return {getOverallBodyHealth=function() return 100 end,getNumPartsBleeding=function() return 0 end,
            getBodyParts=function() return {size=function() return 0 end,get=function() end} end}
    end
    local firstAid=Options.firstAid
    Options.firstAid=function() return true end
    local walked,onBack
    for _=1,80 do
        local n=#p.history
        step(p)
        for index=n+1,#p.history do
            local kind=tostring(p.history[index])
            if not walked and (kind:find("Walk") or kind:find("PathFind")) then walked=true; onBack=worn(p)==2 and bagsOnFloor(p)==0 end
        end
        local a=head(p)
        if a and a:isValid() then a:perform() end
        if walked then break end
    end
    FirstAid.plan,FirstAid.describe,FirstAid.partName,FirstAid.dressable=saved.plan,saved.describe,saved.partName,saved.dressable
    Options.firstAid=firstAid
    assert(walked,"the first aid walk was made")
    assert(onBack,"every bag was back on before it")
    C.stop(p)
end)

test("restoration stops waiting for a bridge that can no longer run: Practice Care off after the first session",function()
    local p=parkAndBridge()
    local state=C.stateFor(p)
    local session=head(p)
    assert(session and session.Type=="Yoga"); session:perform() -- the first session lowers boredom by 48
    assert(C.hungerBridgeWaiting(state),"a second session is expected, so the bags stay off")
    local before=T.now
    enabled=false
    assert(not C.hungerBridgeWaiting(state),"Practice Care off: no more waiting")
    drive(p,60,function() return worn(p)==2 and bagsOnFloor(p)==0 end)
    enabled=true
    assert(worn(p)==2 and bagsOnFloor(p)==0,"the pack is back on")
    assert(T.now-before<60000,"within the quiet spell, not after 180 s: "..(T.now-before)/1000)
    C.stop(p)
end)

-- ------------------------------------------------ fourth review: a mod that takes the queue back
-- AutoAll's reload training queues its next action in a loop of its own whenever the queue is empty.
local function requeuing(p,seconds,onStep)
    for second=1,seconds do
        step(p,1000)
        local a=head(p)
        if a and a.secondNatureOwner and a:isValid() and not tostring(a.Type):find("chop",1,true) then a:perform() end
        if onStep then onStep(second) end
        if not head(p) then ISTimedActionQueue.add(T.action(p,"chop")) end -- the loop: the queue emptied, so queue the next one
    end
end
test("a mod that re-queues its work whenever the queue empties does not win: after the takeover the care reaches the head",function()
    queueMocks()
    for _,level in ipairs({3,4}) do
        local p,foreign=busy(level,0)
        settleIn(p,3); present(p); away(p)
        requeuing(p,300)
        local state=C.stateFor(p)
        assert(foreign.stopped,"level "..level..": the running chop was cleared")
        assert(care(p)>0 and count(p,"eat")>=1 and p.values.HUNGER<(level==4 and .95 or .6),
            "level "..level..": the food in the crate was reached and eaten: care "..care(p).." eat "..count(p,"eat").." hunger "..p.values.HUNGER)
        assert((state.tally.takeovers or 0)<=2,"level "..level..": bounded, not one clear after another: "..tostring(state.tally.takeovers))
        C.stop(p)
    end
    ISTimedActionQueue.addAfter=nil
end)
test("the hold is bounded: it clears what is added a few times, and never with the player present",function()
    local p=busy(3,0)
    local state=C.stateFor(p)
    settleIn(p,3); present(p); away(p)
    local now=T.now
    state.takeOver=true
    state.takeOverHold={at=now,clears=0}
    local clears=0
    for _=1,10 do
        ISTimedActionQueue.add(T.action(p,"chop"))
        local q=ISTimedActionQueue.getTimedActionQueue(p).queue
        if C.holdQueue(p,state,q,now) then clears=clears+1 end
        now=now+100
    end
    assert(clears==4,"four clears, then the hold ends: "..clears)
    assert(state.takeOverHold==nil)
    state.takeOverHold={at=now,clears=0}
    present(p)
    ISTimedActionQueue.add(T.action(p,"chop"))
    assert(not C.holdQueue(p,state,ISTimedActionQueue.getTimedActionQueue(p).queue,T.now) and state.takeOverHold==nil,"the player is back: nothing cleared")
    C.stop(p)
end)

-- ------------------------------------------------ fifth review: the player back by mouse, a plan gone
test("after I am going AFK, a click or key in the last few seconds rules out a takeover and ends the hold; the pointer alone does not",function()
    local p=busy(3,0)
    local state=C.stateFor(p)
    settleIn(p,3)
    Presence.pin(p,true)
    local oldX,oldY,oldDown=getMouseX,getMouseY,isMouseButtonDown
    local mx,button=0,nil
    getMouseX=function() return mx end
    getMouseY=function() return 0 end
    isMouseButtonDown=function(index) return index==button end
    Presence.observe(p,T.now)
    T.now=T.now+6000
    assert(Presence.away(p,T.now) and not C.takeOverBlocked(p,state,T.now),"pinned and quiet: a takeover may go ahead")
    -- A jiggler or a nudge: the pointer moves every few seconds, the pin stands, nothing is blocked.
    for _=1,10 do mx=mx+1; Presence.observe(p,T.now); T.now=T.now+3000 end
    assert(Presence.away(p,T.now) and not C.takeOverBlocked(p,state,T.now),"the pointer alone is no veto after I am going AFK")
    -- The player clicks (to queue their own work): somebody is there, any button, the middle one too.
    for _,index in ipairs({0,1,2}) do
        button=index
        Presence.observe(p,T.now)
        button=nil
        assert(C.takeOverBlocked(p,state,T.now),"button "..index.." clicked just now")
        T.now=T.now+6000
        assert(not C.takeOverBlocked(p,state,T.now),"quiet again after a few seconds")
    end
    -- A hold that began before the click ends instead of clearing the work queued with it.
    state.takeOverHold={at=T.now-2000,clears=0}
    button=0; Presence.observe(p,T.now-1000); button=nil
    local mine=T.action(p,"chop")
    ISTimedActionQueue.add(mine)
    T.now=T.now+5500
    assert(not C.holdQueue(p,state,ISTimedActionQueue.getTimedActionQueue(p).queue,T.now) and state.takeOverHold==nil,
        "the hold ends instead of clearing the new work")
    assert(not mine.stopped and not mine.cancelled)
    getMouseX,getMouseY,isMouseButtonDown=oldX,oldY,oldDown
    C.stop(p)
end)
test("unpausing is presence, and a clock set back does not hold the veto for the length of the correction",function()
    local p=busy(3,0)
    local state=C.stateFor(p)
    settleIn(p,3)
    Presence.pin(p,true)
    Presence.observe(p,T.now)
    T.now=T.now+6000
    assert(not C.takeOverBlocked(p,state,T.now),"pinned and quiet")
    -- The game paused; the click on Play is released before the next player update samples it.
    Presence.paused(p)
    Presence.observe(p,T.now)
    -- (Presence reads the wall clock, which is T.now here.)
    assert(C.takeOverBlocked(p,state,T.now),"unpausing counts as input for a few seconds")
    T.now=T.now+6000
    assert(not C.takeOverBlocked(p,state,T.now),"unpausing counts as input for a few seconds")
    -- The wall clock goes back an hour (getTimestampMs follows the system clock).
    T.now=T.now-3600000
    assert(C.takeOverBlocked(p,state,T.now),"the moment of the jump")
    T.now=T.now+6000
    assert(not C.takeOverBlocked(p,state,T.now),"a few seconds later, not an hour: quiet counts from the jump")
    C.stop(p)
end)
test("the hold ends when the care it cleared for is no longer possible",function()
    enabled=false
    local p=busy(3,0,{crate=false,boredom=100,meditation=10})
    local state=C.stateFor(p)
    settleIn(p,3); present(p); away(p)
    state.takeOverHold={at=T.now,clears=0}
    local again=T.action(p,"chop")
    ISTimedActionQueue.add(again)
    assert(not C.holdQueue(p,state,ISTimedActionQueue.getTimedActionQueue(p).queue,T.now) and state.takeOverHold==nil,
        "nothing to eat and no practice: the hold clears nothing")
    assert(not again.stopped and not again.cancelled)
    enabled=true
    C.stop(p)
end)

-- ------------------------------------------------ fourth review: a head that does not progress, whatever it is
test("a stalled head of any type ahead of a carried bite or an Open and Eat is cleared after the stall time and the survivor eats: a transfer, a book, a weapon swap",function()
    for _,kind in ipairs({"ISInventoryTransferAction","ISReadABook","ISEquipWeaponAction"}) do
        -- A bite carried: the chooser waits right behind the running head.
        queueMocks()
        local p,foreign=busy(4,0,{crate=false,head=kind})
        local snack=T.add(p.inventory,T.item("Food"))
        settleIn(p,3); present(p); away(p)
        for _=1,200 do
            step(p,1000)
            local a=head(p)
            if a and a~=foreign and a:isValid() then a:perform() end
        end
        assert(foreign.stopped,kind..": the stalled head was stopped")
        assert(not snack.container and count(p,"eat")==1 and p.values.HUNGER<.5,kind..": the bite was eaten, hunger "..p.values.HUNGER)
        C.stop(p)
        ISTimedActionQueue.addAfter=nil
        -- An Open and Eat behind it, and food in the crate besides: the queue is cleared, meal
        -- included (it never started), and Autopilot fetches the food itself.
        p,foreign=busy(4,0,{head=kind})
        local meal=openAndEat(p)
        local ate
        meal[2].effect=function() ate=true end
        settleIn(p,3); present(p); away(p)
        for _=1,200 do
            step(p,1000)
            local a=head(p)
            if a and a~=foreign and a:isValid() then a:perform() end
        end
        assert(foreign.stopped and not ate,kind..": the stalled head was stopped, and the meal that never started went with it")
        assert(care(p)>0 and p.values.HUNGER<.95,kind..": Autopilot ate from the crate instead, hunger "..p.values.HUNGER)
        C.stop(p)
    end
end)
for _,bleeding in ipairs({0,1}) do
    test("a producer inserting ahead of a starving survivor yields for a meal, bleeding parts "..bleeding,function()
        queueMocks()
        local p=busy(4,0,{crate=false,head="crafting"})
        p.bleeding=bleeding
        local snack=T.add(p.inventory,T.item("Food"))
        present(p); away(p)
        local finished=0
        for second=1,30 do
            step(p,1000)
            local a=head(p)
            if a and a.Type=="crafting" and second%2==0 then
                Q.addAfter(a,T.action(p,"crafting"))
                a:perform()
                finished=finished+1
            elseif a and a.Type~="crafting" and a:isValid() then a:perform() end
        end
        assert(finished>=2,"Multiple foreign actions finished ahead of the same meal")
        assert(not snack.container and count(p,"eat")==1 and p.values.HUNGER<.5,"The meal finishes despite the repeated insertion")
        C.stop(p)
        Q.addAfter=nil
    end)
end

-- Review of 0.14.1: when first aid cannot start (no dressing), the meal within reach still goes ahead.
test("bleeding with no dressing does not hold up a meal within reach: away, the work is cleared and the survivor eats",function()
    local p,foreign=busy(4,0)
    p.bleeding=1
    settleIn(p,3); present(p); away(p)
    for _=1,90 do
        step(p,1000)
        local a=head(p)
        if a and a~=foreign and a:isValid() then a:perform() end
    end
    assert(foreign.stopped,"the long work was cleared")
    assert(count(p,"eat")>=1 and p.values.HUNGER<.95,"and the food in the crate was eaten: "..p.values.HUNGER)
    C.stop(p)
end)
-- The bleeding guard refuses reading and practice, so with no dressing and only a book to offer
-- nothing is cleared: clearing would leave the work gone and no care queued.
test("bleeding with no dressing and only a book in reach clears nothing",function()
    local p,foreign=busy(0,0,{crate=false,boredom=80})
    p.values.HUNGER,p.hungerMoodle=0,0
    p.bleeding=1
    local shelf=T.container(1,0)
    T.add(shelf,T.item("Literature",{boredom=-30,data={literatureTitle="BleedFixture"}}))
    p.available={shelf}
    settleIn(p,3); present(p); away(p)
    settleIn(p,40)
    assert(not foreign.stopped,"the work stands: nothing the bleeding guard allows could replace it")
    C.stop(p)
end)
-- What "at the controls" means for maps, dialogs and menus: input in the last 15 seconds; after I am
-- going AFK only deliberate input (a key, a click, a step), so a mouse nudge or jiggler does not count.
test("attending: 15 seconds of input, and after I am going AFK only deliberate input",function()
    local p=T.playerNew()
    local oldX,oldY,oldDown=getMouseX,getMouseY,isMouseButtonDown
    local mx=0
    getMouseX=function() return mx end; getMouseY=function() return 0 end; isMouseButtonDown=function() return false end
    Presence.touch(p,T.now); Presence.observe(p,T.now)
    assert(Presence.attending(p,T.now+14000) and not Presence.attending(p,T.now+15000),"input within 15 seconds")
    T.now=T.now+20000
    mx=5; Presence.observe(p,T.now)
    assert(Presence.attending(p,T.now),"not pinned: the pointer is input")
    Presence.pin(p,true)
    T.now=T.now+20000
    mx=9; Presence.observe(p,T.now)
    assert(not Presence.attending(p,T.now),"after I am going AFK the pointer alone is not")
    Presence.touch(p,T.now)   -- what a key press does for this survivor (Presence.key)
    assert(Presence.attending(p,T.now),"a key is")
    getMouseX,getMouseY,isMouseButtonDown=oldX,oldY,oldDown
end)
-- Mood alone interrupts other work only from its second moodle (boredom 50, unhappiness 45): a little
-- boredom waits for a free queue, the user's 80% boredom does not.
test("mood interrupts other work while away only from the second moodle",function()
    for _,case in ipairs({{boredom=20,takes=false},{boredom=80,takes=true}}) do
        local p,foreign=busy(0,0,{crate=false,boredom=case.boredom})
        p.values.HUNGER,p.hungerMoodle=0,0
        local shelf=T.container(1,0)
        T.add(shelf,T.item("Literature",{boredom=-30,data={literatureTitle="MoodFixture"..case.boredom}}))
        p.available={shelf}
        settleIn(p,3); present(p); away(p)
        settleIn(p,30)
        assert((foreign.stopped and true or false)==case.takes,"boredom "..case.boredom..": interrupted="..tostring(foreign.stopped))
        C.stop(p)
    end
end)
test("a head that keeps changing is progressing: a chain of short actions is not a stall, and the bite is eaten between them",function()
    queueMocks()
    local p,foreign=busy(4,0,{crate=false,head="chop"})
    local snack=T.add(p.inventory,T.item("Food"))
    settleIn(p,3); present(p); away(p)
    local chops,startedAt={foreign},T.now
    for _=1,70 do
        step(p,1000)
        local a=head(p)
        -- Each chop ends before the stall time, the way a chain of short chops does, and the next is queued.
        if a and tostring(a.Type):find("chop",1,true) and T.now-startedAt>=3000 then
            a:perform()
            local nextChop=T.action(p,"chop"..#chops)
            ISTimedActionQueue.add(nextChop); chops[#chops+1]=nextChop
            startedAt=T.now
        elseif a and not tostring(a.Type):find("chop",1,true) and a:isValid() then a:perform() end
    end
    for _,chop in ipairs(chops) do assert(not chop.stopped,"no head of the chain was stopped") end
    assert(takeoverLines(p)==p.takeoverBase,"no takeover")
    assert(not snack.container and count(p,"eat")==1,"the bite went between two chops")
    C.stop(p)
    ISTimedActionQueue.addAfter=nil
end)

-- ------------------------------------------------ fourth review: one admission for every practice plan
test("direct Meditation for hunger during a posture retry: nothing is cleared for it; once the retry is over the takeover goes ahead and Meditation starts",function()
    local p,foreign=busy(3,1,{crate=false,boredom=5,meditation=10})
    settleIn(p,3); present(p)
    local state=C.stateFor(p)
    assert(C.hungerPlan(p,state),"Meditation is the plan itself, with no Yoga bridge")
    away(p)
    state.postureRetryAt=T.now+55000 -- the 55 s retry after Lifestyle's posture failure
    assert(C.practiceBlocked(state,T.now),"the runner would not start a practice")
    settleIn(p,30)
    assert(not foreign.stopped and takeoverLines(p)==p.takeoverBase and count(p,"Meditation")==0,"nothing cleared during the retry: "..C.status(p).message)
    for _=1,60 do
        step(p,1000)
        local a=head(p)
        if a and a.Type=="Meditation" then break end
        if a and a~=foreign and not tostring(a.Type):find("chop",1,true) then a:perform() end
    end
    assert(foreign.stopped and takeoverLines(p)>p.takeoverBase and count(p,"Meditation")==1,"after the retry: cleared, then Meditation: "..C.status(p).message)
    C.stop(p)
end)

-- ------------------------------------------------ fourth review: the bridge keeps its fallback
test("food that appears before the first pose and vanishes once Yoga yielded: that session is not a failed one, and the bridge goes on at Critical",function()
    walkStub()
    local p=survivor({level=4,hunger=.95,boredom=100})
    local state=C.stateFor(p)
    local yoga
    for _=1,60 do
        step(p,1000)
        local a=head(p)
        if a and a.Type=="Yoga" then yoga=a; break end
        if a then a:perform() end
    end
    assert(yoga and state.hungerBridge and state.hungerBridge.sessions==1,"the bridge's first session is running")
    assert(p.values.BOREDOM==100,"not one pose yet")
    -- Food becomes known before any pose...
    local crate=T.container(6,0)
    local meal=T.add(crate,T.item("Food"))
    p.available={crate}
    local find=Nearby.find
    Nearby.find=function(_,kind) if kind=="food" then return {square=crate.square,key="6:0:0",container=crate} end end
    for _=1,20 do
        step(p,1000)
        if head(p)~=yoga then break end
    end
    assert(head(p)~=yoga,"Yoga yielded to the food")
    -- ...and is gone (eaten by someone, rotten, never there) before the walk got anywhere.
    T.remove(crate,meal)
    p.available={}
    Nearby.find=find
    local sessions
    for _=1,300 do
        step(p,1000)
        perform(p,nil,true)
        sessions=count(p,"Yoga")
        if sessions>=2 then break end
    end
    assert(sessions>=2,"Yoga started again after the food was gone: "..tostring(sessions).." "..C.status(p).message)
    assert(not state.hungerBridge.stalled,"the yielded session did not stall the bridge")
    C.stop(p)
end)

print("STARVING PASS "..passed.." cases (explicit game-boundary doubles)")
