-- Autopilot when nothing needs doing: the real scheduler, with native actions,
-- clock and Lifestyle doubled. Expected values come from the game's and
-- Lifestyle's own rules, cited where they are used.
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil
local T,C,Q=SecondNatureTest,SecondNatureTest.controller,ISTimedActionQueue
local Options=require "SecondNature/Autopilot/Options"
local Presence = SecondNatureTest.presence
local Facts=require "SecondNature/Autopilot/WellnessFacts"
local Supplies=require "SecondNature/Autopilot/Supplies"
local Idle=require "SecondNature/Autopilot/Idle"
local Recovery=require "SecondNature/Autopilot/Recovery"
CharacterStat.STRESS,CharacterStat.UNHAPPINESS="STRESS","UNHAPPINESS"
local switches
Options.idlePrepare=function() return switches.prepare end
Options.idleStudy=function() return switches.study end
Options.idleStock=function() return switches.stock end
Options.idleBottles=function() return switches.bottles end
Options.practiceCare=function() return true end
Options.strictRecoveryTier=function() return false end
-- "Relief tier: Perfect", the default: the highest tier unlocked at or below it.
Options.minimumTier=function(group,kind) return group=="recovery" and kind=="meditation" and 3 or 0 end
function getModInfoByID(id) if id=="LifestyleHobbies" then return {getModVersion=function() return Facts.version end} end end
function getGameSpeed() return 1 end
-- day is the game's nights survived, which goes up at 07:00; world age counts
-- from 07:00 too (GameTime.getWorldAgeHours in projectzomboid.jar).
local clock={hour=9,day=3}
local function worldAge() return clock.day*24+(clock.hour-7)%24 end
function getGameTime() return {getNightsSurvived=function() return clock.day end,getTimeOfDay=function() return clock.hour end,
    getWorldAgeHours=worldAge,getMinutesPerDay=function() return 60 end} end
Perks.Carpentry={name="Carpentry",getName=function() return "Carpentry" end}
SkillBook.Carpentry={perk=Perks.Carpentry}

local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function step(p,ms) T.now=T.now+(ms or 250); C.update(p) end
local function steps(p,n,ms) for _=1,n do step(p,ms) end end
local function count(p,id) local n=0; for _,kind in ipairs(p.history) do if kind==id then n=n+1 end end; return n end
-- Ticks where every queued native action finishes as soon as it starts.
local function live(p,n) for _=1,n do step(p); local a=head(p); if a then a:perform() end end end
local function mindful(p,v) p.data.LSMoodles.MindfulState.Value=v end
local function survivor(meditation)
    switches={prepare=true,study=true,stock=true,bottles=true}
    Presence.policy.idle,Recovery.dangerQuietMs=0,0
    clock.hour,clock.day=9,3
    SandboxVars.Text={DividerMeditationNew=true}
    local p=T.playerNew()
    p.meditation,p.sitting,p.noXP=meditation or 0,true,true
    p.carpentry,p.pagesRead=0,{}
    local perk=p.getPerkLevel
    function p:getPerkLevel(which) if which==Perks.Carpentry then return self.carpentry end return perk(self,which) end
    function p:getAlreadyReadPages(fullType) return self.pagesRead[fullType] or 0 end
    function p:getPrimaryHandItem() return nil end
    function p:getSecondaryHandItem() return nil end
    function p:getPainEffect() return 0 end
    function p:getPainDelta() return 0 end
    return p
end
local function book(from,to,pages,read)
    local item=T.item("Literature",{skill="Carpentry",fullType="Base.BookCarpentry"..from,name="Carpentry "..from})
    item.pages,item.read,item.from,item.to=pages or 220,read or 0,from,to
    function item:getNumberOfPages() return self.pages end
    function item:getLvlSkillTrained() return self.from end
    function item:getMaxLevelTrained() return self.to end
    function item:getAlreadyReadPages() return self.read end
    return item
end
-- The native read turns pages; finishing it reads the whole book (ISReadABook:perform).
local nativeRead=ISReadABook.new
ISReadABook.new=function(self,p,item)
    local a=nativeRead(self,p,item)
    local effect=a.effect
    a.effect=function() if effect then effect() end; item.read=item.pages; p.pagesRead[item:getFullType()]=item.pages end
    a.item=item
    return a
end
ISInventoryPaneContextMenu.transferIfNeeded=function(player,item)
    if item:getContainer()~=player:getInventory() then
        ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(player,item,item:getContainer(),player:getInventory()))
    end
end
local function start(p) local ok,why=C.start(p,"recovery",false); assert(ok,why) end
local function await(p,wanted,limit)
    for _=1,limit or 40 do
        step(p)
        local a=head(p)
        if a and a.Type==wanted then return a end
        if a and (a.Type=="stand" or a.Type=="ISInventoryTransferAction") then a:perform() end
    end
    error("Expected "..wanted.."; "..tostring(C.status(p).phase).." "..tostring(C.status(p).message))
end
local n=0
local function test(name,fn) fn(); n=n+1; print("PASS "..name) end

-- Units: the game's and Lifestyle's own rules --------------------------------

test("a skill book is useful only for the level it teaches, until its pages are read",function()
    -- ISReadABook: too hard while LvlSkillTrained > level + 1; nothing left once
    -- MaxLevelTrained < level + 1; pages are the survivor's own count per book type
    -- (getDuration sets the book's count from it before reading).
    local p=survivor()
    local first=book(1,2)
    assert(Supplies.skillBookInfo(p,first).skill=="Carpentry")
    p.carpentry=1; assert(Supplies.skillBookInfo(p,first))
    p.carpentry=2; assert(select(2,Supplies.skillBookInfo(p,first))=="already-past")
    p.carpentry=0; assert(select(2,Supplies.skillBookInfo(p,book(3,4)))=="too-advanced")
    p.carpentry=2; assert(Supplies.skillBookInfo(p,book(3,4)))
    p.carpentry=0; first.read=220; assert(Supplies.skillBookInfo(p,first),"another survivor's reading is not this one's")
    first.read=0; p.pagesRead["Base.BookCarpentry1"]=220; assert(select(2,Supplies.skillBookInfo(p,first))=="finished")
    p.pagesRead["Base.BookCarpentry1"]=37; assert(Supplies.skillBookInfo(p,first).read==37)
    assert(Supplies.skillBookInfo(p,T.item("Literature",{skill="Fitness"}))==nil,"no SkillBook entry: leisure literature")
    p.traits[CharacterTrait.ILLITERATE]=true; T.add(p.inventory,first)
    assert(Supplies.skillBook(p)==nil and select(3,Supplies.skillBook(p))=="illiterate")
end)

test("a started book first, then the lowest levels, then one already in hand",function()
    local p=survivor(); p.carpentry=2
    local shelf=T.container(1,0); p.available={shelf}
    local low,high=T.add(shelf,book(1,2)),T.add(p.inventory,book(3,4))
    p.carpentry=1
    assert(Supplies.skillBook(p).item==low,"levels 1-2 before 3-4 for Carpentry 1")
    p.carpentry=2
    assert(Supplies.skillBook(p).item==high,"levels 1-2 are past at Carpentry 2")
    local other=T.add(shelf,book(3,4)); other.fullType="Base.BookCarpentry3b"
    p.pagesRead["Base.BookCarpentry3b"]=40
    assert(Supplies.skillBook(p).item==other,"a book already started comes first")
end)

test("evening runs from 19:00 until 05:00 and belongs to the day it began",function()
    assert(Idle.isEvening(19*60) and Idle.isEvening(23*60+59) and Idle.isEvening(0) and Idle.isEvening(4*60+59))
    assert(not Idle.isEvening(18*60+59) and not Idle.isEvening(5*60) and not Idle.isEvening(12*60) and not Idle.isEvening(nil))
    -- Day 3 at 20:00 and 02:00 the same night (nights still 3 until 07:00); day 4 at 20:00.
    assert(Idle.eveningKey(3*24+13)==3 and Idle.eveningKey(3*24+19)==3 and Idle.eveningKey(4*24+13)==4)
end)

-- Prepare ahead --------------------------------------------------------------

test("idle builds the relief Mindfulness tier ahead of need, then rests",function()
    -- Lifestyle unlocks Strong Mindfulness at Meditation 6 and Perfect at 10
    -- (WellnessFacts.meditationUnlocks from its source): Perfect clamps to Strong.
    local p=survivor(6)
    start(p)
    local a=await(p,"Meditation")
    local goal=C.status(p).tierGoal
    assert(goal and goal.kind=="meditation" and goal.target==2 and goal.current==0,"Strong Mindfulness is the goal")
    mindful(p,0.4) -- Lifestyle's Strong threshold
    step(p)
    assert(a.stopped and not C.status(p).tierGoal,"reached: the practice ends and the goal with it")
    steps(p,40,1000)
    assert(count(p,"Meditation")==1,"nothing to renew while Strong lasts")
    mindful(p,0.2) -- one Lifestyle step down: Basic
    steps(p,40,1000)
    assert(count(p,"Meditation")==1,"rests five minutes after reaching it, even after a lapse")
    steps(p,300,1000)
    assert(count(p,"Meditation")==2,"renewed once the rest is over")
    C.stop(p)
end)

test("below Meditation 3 there is no Mindfulness to build",function()
    local p=survivor(2)
    start(p); steps(p,40)
    assert(count(p,"Meditation")==0 and not C.status(p).tierGoal)
    C.stop(p)
end)

test("off means off",function()
    local p=survivor(6); switches.prepare=false
    start(p); steps(p,40)
    assert(count(p,"Meditation")==0)
    C.stop(p)
end)

test("a need comes before any idle work",function()
    local p=survivor(6)
    p.values.THIRST,p.thirstMoodle=.3,1
    start(p); steps(p,40)
    assert(count(p,"Meditation")==0 and count(p,"read")==0,"thirsty with nothing to drink: no meditating ahead")
    C.stop(p)
end)

test("nothing starts while someone is at the controls, and input lets go at once",function()
    local p=survivor(6)
    Presence.policy.idle=120000
    start(p)
    -- Ticks a quarter second apart: a longer gap is not someone sitting idle.
    steps(p,400)
    assert(count(p,"Meditation")==0,"100 s alone is not idle yet")
    steps(p,100)
    assert(count(p,"Meditation")==1,"two minutes alone is")
    local a=head(p)
    p.movementInput=true; step(p); p.movementInput=false
    steps(p,8)
    assert(a.stopped and not C.status(p).tierGoal,"a step takes the survivor back and ends the goal, which does not wait")
    steps(p,400)
    assert(count(p,"Meditation")==1,"and it waits for another two minutes alone")
    C.stop(p)
end)

test("an unrelated job can take the queue from preventive Meditation even when unattended",function()
    local p=survivor(6)
    local oldTakeOver=Options.takeOver
    Options.takeOver=function() return true end
    start(p)
    local meditation=await(p,"Meditation")
    step(p,Options.awayMs()+1)
    assert(head(p)==meditation and not meditation.stopped,"preventive Meditation is still running")
    local waiter=T.action(p,"chop")
    Q.add(waiter)
    step(p)
    assert(C.status(p).away and meditation.stopped and head(p)==waiter and not waiter.cancelled)
    C.stop(p)
    Options.takeOver=oldTakeOver
end)

test("a need that comes during the meditation ends it, with nothing at hand for it",function()
    local p=survivor(6)
    start(p)
    local a=await(p,"Meditation")
    p.values.THIRST,p.thirstMoodle=.3,1 -- no drink anywhere
    steps(p,4)
    assert(a.stopped and not C.status(p).tierGoal,"optional meditation gives way to an unmet need")
    p.values.THIRST,p.thirstMoodle=.6,4 -- critical, then back to the first moodle, still unmet
    steps(p,8)
    p.values.THIRST,p.thirstMoodle=.3,1
    steps(p,40)
    assert(count(p,"Meditation")==1,"not resumed while the need lasts")
    p.values.THIRST,p.thirstMoodle=0,0
    steps(p,10)
    assert(count(p,"Meditation")==2,"met: built ahead again")
    C.stop(p)
end)

test("a hand on the mouse ends the meditation and the read",function()
    local p=survivor(6)
    Presence.policy.idle=120000
    start(p)
    steps(p,500)
    local a=head(p)
    assert(a and a.Type=="Meditation","idle for two minutes")
    Presence.touch(p,T.now)
    steps(p,4)
    assert(a.stopped and not C.status(p).tierGoal,"someone is back: the meditation ends")
    C.stop(p)
    p=survivor(0)
    Presence.policy.idle=120000
    T.add(p.inventory,book(1,2))
    start(p)
    steps(p,500)
    a=head(p)
    assert(a and a.Type=="read")
    Presence.touch(p,T.now)
    steps(p,4)
    assert(a.stopped and C.status(p).phase~="studying","someone is back: the book is put down")
    steps(p,400)
    assert(count(p,"read")==1,"and stays down for two minutes")
    C.stop(p)
end)

test("zombies in view end the meditation and the read, and nothing idle starts meanwhile",function()
    local p=survivor(6)
    start(p)
    C.setAway(p,true) -- away: only the danger itself can hold idle work back
    local a=await(p,"Meditation")
    p.zombies=1
    steps(p,8)
    assert(a.stopped,"danger: the meditation ends")
    steps(p,200)
    assert(count(p,"Meditation")==1,"nothing idle while zombies are in view")
    p.zombies=0
    Recovery.dangerQuietMs=120000
    steps(p,400)
    assert(count(p,"Meditation")==1,"out of view is not gone: it waits")
    steps(p,100)
    assert(count(p,"Meditation")==2,"two quiet minutes later: built ahead again")
    Recovery.dangerQuietMs=0
    C.stop(p)
    p=survivor(0)
    T.add(p.inventory,book(1,2))
    start(p)
    a=await(p,"read")
    p.zombies=1
    steps(p,8)
    assert(a.stopped,"danger: the book is put down")
    steps(p,200)
    assert(count(p,"read")==1,"and not picked up while zombies are in view")
    C.stop(p)
end)

test("a tired survivor rests before any idle work",function()
    local p=survivor(6)
    T.add(p.inventory,book(1,2))
    p.values.ENDURANCE=.5
    start(p); steps(p,40)
    assert(count(p,"Meditation")==0 and count(p,"read")==0,"low endurance: rest first")
    C.stop(p)
end)

test("a spot where the survivor cannot sit is not tried again and again",function()
    local p=survivor(6)
    p.sitting=false
    function p:reportEvent(event) self.postureEvents=(self.postureEvents or 0)+1 end
    start(p)
    steps(p,960) -- four minutes
    assert(count(p,"Meditation")==0 and (p.postureEvents or 0)==1,"one try, then a long rest: "..tostring(p.postureEvents))
    C.stop(p)
end)

test("bottles are filled on a walk only while away, never while backing off",function()
    local p=survivor(0)
    local refill,search=Options.refill,Options.searchNearby
    Options.refill,Options.searchNearby=function() return true end,function() return true end
    local bottle=T.add(p.inventory,T.water({capacity=1}))
    bottle.fullType="Base.WaterBottle"; bottle.fluid.amount=.2
    local bottles
    for _,activity in ipairs(Idle.activities) do if activity.id=="bottles" then bottles=activity end end
    local state={recovery=true}
    local _,why=bottles.run(p,state,T.now)
    assert(why=="not-away",why)
    Presence.pin(p,true)
    state.tripsAt,state.setbacks=T.now+60000,{at=T.now}
    _,why=bottles.run(p,state,T.now)
    assert(why=="backing-off",why)
    Presence.pin(p,false)
    Options.refill,Options.searchNearby=refill,search
end)

-- Study ------------------------------------------------------------------

test("a carried skill book is read, a need puts it down, and it is not picked up while the need lasts",function()
    local p=survivor(0)
    local item=T.add(p.inventory,book(1,2))
    start(p)
    local a=await(p,"read")
    assert(a.item==item and C.status(p).phase=="studying")
    p.values.HUNGER,p.hungerMoodle=.3,1
    step(p)
    assert(a.stopped,"hunger puts the book down")
    steps(p,60,1000)
    assert(count(p,"read")==1,"no food, still hungry: the book stays down")
    p.values.HUNGER,p.hungerMoodle=0,0
    steps(p,10)
    assert(count(p,"read")==2,"fed: the book is picked up again")
    C.stop(p)
end)

test("a book within reach is borrowed for the read and goes back after",function()
    local p=survivor(0)
    local shelf=T.container(1,0); p.available={shelf}
    local item=T.add(shelf,book(1,2))
    start(p)
    local a=await(p,"read")
    assert(item:getContainer()==p.inventory,"taken into the hands to read, as the game's own Read does")
    a:perform()
    for _=1,20 do
        step(p)
        local h=head(p)
        if h then h:perform() end
        if item:getContainer()==shelf then break end
    end
    assert(item:getContainer()==shelf,"back on its shelf")
    steps(p,20)
    assert(count(p,"read")==1,"finished: not read again")
    C.stop(p)
end)

test("a book is put down for a step too, and goes back",function()
    local p=survivor(0)
    local shelf=T.container(1,0); p.available={shelf}
    local item=T.add(shelf,book(1,2))
    start(p)
    local a=await(p,"read")
    p.movementInput=true; step(p); p.movementInput=false
    assert(a.stopped)
    Presence.policy.idle=120000
    for _=1,40 do
        step(p,500)
        local h=head(p)
        if h then h:perform() end
        if item:getContainer()==shelf then break end
    end
    assert(item:getContainer()==shelf,"interrupted, the borrowed book still goes back")
    C.stop(p)
end)

test("asleep mid-read, a borrowed book still goes back on waking",function()
    local p=survivor(0)
    local shelf=T.container(1,0); p.available={shelf}
    local item=T.add(shelf,book(1,2))
    start(p)
    await(p,"read")
    -- The game lies the survivor down by clearing the queue.
    Q.clear(p); p.asleep=true
    steps(p,4)
    p.asleep=false
    for _=1,40 do
        step(p,500)
        local h=head(p)
        if h then h:perform() end
        if item:getContainer()==shelf then break end
    end
    assert(item:getContainer()==shelf,"back on its shelf after waking")
    C.stop(p)
end)

-- Stock up -----------------------------------------------------------------

test("nothing at hand in the evening: looked for again in a while",function()
    local p=survivor(0); switches.study=false
    clock.hour=20
    p.values.THIRST=.06
    start(p); live(p,20)
    assert(count(p,"drink")==0)
    local bottle=T.add(p.inventory,T.water({capacity=2})); bottle.fluid.amount=2
    live(p,20)
    assert(count(p,"drink")==0,"not every tick")
    for _=1,620 do step(p,1000); local a=head(p); if a then a:perform() end end
    assert(count(p,"drink")==1,"ten minutes later the new bottle is found")
    C.stop(p)
end)

test("in the evening a sip from what is at hand, once a night",function()
    local p=survivor(0); switches.study=false
    local bottle=T.add(p.inventory,T.water({capacity=2}))
    bottle.fluid.amount=2
    clock.hour=20
    p.values.THIRST=.06 -- below the first moodle: no need yet
    start(p); live(p,20)
    assert(count(p,"drink")==1 and p.values.THIRST<.06,"topped up for the night")
    p.values.THIRST=.06
    live(p,40)
    assert(count(p,"drink")==1,"once an evening")
    clock.hour=1 -- after midnight, before 07:00: still the same night
    p.values.THIRST=.06
    live(p,40)
    assert(count(p,"drink")==1,"after midnight is still the same night")
    clock.day=4
    clock.hour=20
    live(p,20)
    assert(count(p,"drink")==2,"and again the next evening")
    clock.day,clock.hour=5,12; p.values.THIRST=.06
    live(p,40)
    assert(count(p,"drink")==2,"not in the daytime")
    C.stop(p)
end)

-- The Cooking job: Autopilot asked to cook ------------------------------------

test("Cooking starts as Autopilot asked to cook, ends into plain Autopilot, and stops like any job",function()
    local Kitchen=require "SecondNature/Autopilot/Kitchen"
    local Jobs=require "SecondNature/Autopilot/Jobs"
    local Registry=require "SecondNature/Autopilot/Registry"
    local Alerts=require "SecondNature/Autopilot/Alerts"
    local realNotice,notice=Alerts.notice,nil
    Alerts.notice=function(_,title,detail) notice=title..": "..detail end
    local keepGate=Presence.policy.explore
    Presence.policy.explore=10^9 -- the 30-second wait for a quiet player: the Cooking job does not wait for it
    local real,realScan=Kitchen.practice,Kitchen.scan
    Kitchen.scan=function() return {stoves={},food={},frozen={},fridges={},bases={},ingredients={},vessels={},taps={},ready=0,dishes=0,heats=0,containers={},fuel={},tinder={},starters={},freezers={},heatList={}} end -- the outlook looks too; there is no kitchen in this harness
    local asked={}
    local reply
    Kitchen.practice=function(player,state,now,forced)
        asked[#asked+1]=forced and true or false
        if reply and forced then state.cookingEnd=reply end
        return false
    end
    local p=survivor(0); switches.study=false
    local realMeals=Options.cookMeals
    Options.cookMeals=function() return false end
    local ok,why=C.start(p,"cooking",false)
    assert(not ok and why:find("cook raw food on a stove",1,true),"Cooking needs its setting on: "..tostring(why))
    Options.cookMeals=function() return true end
    assert(C.check(p,"cooking"))
    assert(C.start(p,"cooking",false))
    local status=C.status(p)
    assert(status.active and status.mode=="recovery" and status.cooking==true and status.plan==nil,"Autopilot, asked to cook")
    assert(Jobs.title(status)=="Cooking" and Registry.shown(status)=="cooking")
    local running={}
    for _,job in ipairs(Jobs.list(p,status)) do if job.running then running[#running+1]=job.id end end
    assert(table.concat(running,",")=="cooking","Cooking is the running job, not Autopilot: "..table.concat(running,","))
    steps(p,6)
    assert(#asked>0 and asked[1]==true,"the cooking practice is asked for, not left to the idle wait")
    local _,again=C.launch(p,"cooking",false)
    assert(C.launch(p,"cooking",false)==false and again=="That is already running.")
    -- Nothing left to cook: Autopilot carries on, as after a plan.
    reply="No spare raw food that would spoil soon is left to cook."
    step(p)
    status=C.status(p)
    assert(status.active and status.mode=="recovery" and not status.cooking,"back to plain Autopilot")
    assert(notice and notice:find("No spare raw food",1,true) and notice:find("Autopilot stays on",1,true),tostring(notice))
    assert(status.phase~="recovering" or status.message~=notice,"the reason is a notice, not a phase that Autopilot's care could be hiding")
    asked={}; reply=nil
    steps(p,6)
    for _,forced in ipairs(asked) do assert(forced==false,"plain Autopilot never asks for the cooking job") end
    -- Back to cooking from Autopilot, then to Autopilot from cooking, then Stop.
    assert(C.launch(p,"cooking",false)); steps(p,6)
    assert(C.status(p).cooking==true,"switched to cooking")
    assert(C.launch(p,"recovery",false)); steps(p,6)
    assert(C.status(p).active and not C.status(p).cooking,"Autopilot again is not blocked as already running")
    assert(C.launch(p,"cooking",false)); steps(p,6)
    C.stop(p,"You stopped Second Nature.","player")
    assert(not C.status(p).active and not C.status(p).cooking)
    Alerts.notice,Presence.policy.explore=realNotice,keepGate
    Kitchen.practice,Kitchen.scan=real,realScan; Options.cookMeals=realMeals
end)

print(n.." idle tests passed")
