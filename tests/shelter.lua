-- The safety ladder's table, the exposure classes and the banner. Expected cells are the plan's table
-- (docs/research/plan.md 4.4), written out by hand; the end-to-end cases are in recovery_steward.lua.
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil
local T=SecondNatureTest
local Shelter,Presence,Registry,Runner=require "SecondNature/Autopilot/Shelter",require "SecondNature/Autopilot/Presence",require "SecondNature/Autopilot/Registry",require "SecondNature/Autopilot/Runner"
local Banner=require "SecondNature/Autopilot/ShelterBanner"
local O=require "SecondNature/Autopilot/Options"
local function passed(t) print("PASS "..t) end

-- The table: level, presence, exposure, setting -> act.
do
    local cases={
        {"clear","away","outdoor","logoff","run"},
        {"wary","present","still","logoff","pause"}, {"wary","present","outdoor","logoff","pause"},
        {"engaged","present","still","logoff","hands-off"}, {"engaged","present","moving","logoff","hands-off"},
        {"wary","away","still","logoff","still"}, {"wary","away","moving","logoff","logoff"}, {"wary","away","outdoor","logoff","logoff"},
        {"wary","away","outdoor","hide","logoff"}, {"wary","away","outdoor","still","still"},
        {"engaged","away","moving","logoff","logoff"}, {"engaged","away","outdoor","hide","logoff"}, {"engaged","away","outdoor","still","still"},
        {"engaged","away","still","still","still"},
        {"wary","unsure","still","logoff","still"}, {"wary","unsure","outdoor","logoff","countdown"},
        {"engaged","unsure","outdoor","logoff","countdown"},
    }
    for _,c in ipairs(cases) do
        local d=Shelter.decide({level=c[1],presence=c[2],exposure=c[3],setting=c[4],engagedMs=0,canHide=false})
        assert(d.act==c[5],table.concat(c," ").." -> "..d.act)
    end
    local function still(ms) return Shelter.decide({level="engaged",presence="away",exposure="still",setting="logoff",engagedMs=ms}).act end
    assert(still(2999)=="still" and still(3000)=="logoff","three seconds engaged")
    assert(Shelter.decide({level="wary",presence="away",exposure="outdoor",setting="hide",canHide=true}).act=="hide","hide first when a room is safe")
    assert(Shelter.decide({level="engaged",presence="unsure",exposure="still",setting="logoff",engagedMs=3000}).after=="logoff")
    assert(Shelter.decide({level="engaged",presence="away",exposure="outdoor",setting="logoff",fleeing=true}).act=="flee","chased on the way in: the way in is the way out")
end
passed("the ladder table")

-- Presence: present under 10 s, unsure to the away time (180 s here), then away; the AFK click is away at once.
do
    for k,v in pairs(T.presencePolicy) do Presence.policy[k]=v end
    local p=T.playerNew()
    Presence.touch(p,1000)
    assert(Presence.level(p,10999)=="present" and Presence.level(p,11000)=="unsure")
    assert(Presence.level(p,1000+179999)=="unsure" and Presence.level(p,1000+180000)=="away")
    Presence.pin(p,true); assert(Presence.level(p,1001)=="away")
    Presence.touch(p,1002); assert(Presence.level(p,1003)=="present")
end
passed("present, unsure, away")

-- Exposure classes: "Keep still only" holds work on the move or outdoors while away, and the plan waits rather than ends.
do
    assert(Registry.define({id="walker",kind="training",title="Walker",skills={"Walking"},exposure="moving",unattended=true,
        methods={{id="m",label="m",levels={0,10}}}}))
    local p=T.playerNew()
    Presence.pin(p,true)
    local def=Registry.get("walker")
    assert(not Shelter.entryHeld(p,def,5),"Log off is the default: it runs")
    O.dangerAway=function() return "still" end
    assert(Shelter.entryHeld(p,def,5):find("Keep still only",1,true),"held while away")
    assert(not Shelter.entryHeld(p,Registry.get("reloading"),5),"still work is never held")
    local plan=Runner.new({"walker"},"alternate")
    assert(Runner.advance(p,{plan=plan,loans={}},5)==false and plan.entries[1].status=="waiting" and not plan.ending,"the plan waits, it does not end")
    Presence.touch(p,6)
    assert(not Shelter.entryHeld(p,def,7),"present: it runs")
    O.dangerAway=nil
end
passed("Keep still only holds moving and outdoor work while away")

-- Tick for outdoor work: wary and away leaves, hide first walks, an unsafe hide leaves, Keep still pauses once.
do
    assert(Registry.define({id="yard",kind="training",title="Yard",skills={"Yarding"},exposure="outdoor",methods={{id="m",label="m",levels={0,10}}}}))
    local quits,hides,pauses=0,0,0
    function getCore() return {quit=function() quits=quits+1 end} end
    local p=T.playerNew()
    function getPlayer() return p end
    Shelter.bind({hide=function() hides=hides+1; return true end,pause=function() pauses=pauses+1 end})
    local function state() return {active=true,mode="recovery",plan={current={id="yard"}}} end
    Presence.pin(p,true); p.zombies=1
    local files={}
    function getFileWriter(n) local t={} return {write=function(_,x) t[#t+1]=x end,close=function() files[n]=table.concat(t) end} end
    function getFileReader() return nil end
    Shelter.tick(p,state(),1000)
    assert(quits==1,"away outdoors with a zombie in view: it leaves at once")
    Shelter.forget(p); quits=0
    O.dangerAway=function() return "hide" end
    local canHide=Shelter.canHide; Shelter.canHide=function() return true end
    assert(Shelter.tick(p,state(),2000)==true and hides==1 and quits==0,"hide first")
    Shelter.forget(p)
    Shelter.canHide=function() return false end
    Shelter.tick(p,state(),3000)
    assert(quits==1,"no safe room: it leaves")
    Shelter.canHide=canHide; Shelter.forget(p); quits=0
    O.dangerAway=function() return "still" end
    local s=state(); p.zombies=0
    Shelter.tick(p,s,4000); Shelter.tick(p,s,4250)
    assert(pauses==1 and quits==0,"Keep still only: the work pauses once, no log-off")
    O.dangerAway=nil; getCore=nil; getPlayer=nil
end
passed("outdoor work: leave, hide first, Keep still only")

-- Before leaving: a quick in-place restore the plan can finish runs first (a second or two), then the exit.
do
    local quits,reseats,queued=0,0,{1}
    function getCore() return {quit=function() quits=quits+1 end} end
    local p=T.playerNew()
    function getPlayer() return p end
    function getFileWriter(n) return {write=function() end,close=function() end} end
    Shelter.bind({queueFor=function() return queued end,planGuard=function() reseats=reseats+1; return true end})
    Presence.pin(p,true); p.chasing=1
    local state={active=true,mode="recovery",plan={current={id="yard"}}}
    for t=1,6 do Shelter.tick(p,state,1000+t*250) end
    assert(reseats==1 and quits==0,"engaged long enough, but the restore is still running "..reseats.." "..quits)
    queued={}
    Shelter.tick(p,state,2600)
    assert(quits==1,"restore done: it leaves")
    Shelter.forget(p); quits,reseats,queued=0,0,{1}
    for t=1,12 do Shelter.tick(p,state,10000+t*250) end
    for t=1,12 do Shelter.tick(p,state,20000+t*250) end
    assert(quits==1,"a restore that does not finish in 2.5 seconds is not waited for")
    getCore=nil; getPlayer=nil
end
passed("a quick restore first, then the exit")

-- After danger: still work waits ten quiet seconds, moving or outdoor work a minute.
do
    local still,moving={dangerSeenAt=1000},{dangerSeenAt=1000,plan={current={id="walker"}}}
    assert(Shelter.afterDanger(still,10999) and not Shelter.afterDanger(still,11000),"ten seconds")
    assert(Shelter.afterDanger(moving,60999) and not Shelter.afterDanger(moving,61000),"a minute")
    assert(not Shelter.afterDanger({},5000))
end
passed("after danger")

-- The banner and the load note.
do
    UIFont={Small=1,Medium=2}
    function getTextManager() return {getFontHeight=function() return 16 end,MeasureStringX=function(_,_,t) return #t*7 end} end
    local core={getScreenWidth=function() return 1920 end,getScreenHeight=function() return 1000 end}
    function getCore() return core end
    local Widget={} Widget.__index=Widget
    function Widget:derive() return setmetatable({},{__index=Widget}) end
    function Widget:new(x,y,w,h) return setmetatable({x=x,y=y,width=w,height=h},{__index=self}) end
    for _,n in ipairs({"initialise","setHeight","setX","setY","bringToTop","removeFromUIManager","addToUIManager","setVisible","addChild"}) do Widget[n]=function() end end
    function Widget:setWidth(v) self.width=v end
    function Widget:setTitle(t) self.title=t end
    ISPanel=Widget:derive(); ISButton=setmetatable({},{__index=Widget})
    function ISButton:new(x,y,w,h,title,target,fn) local o=Widget.new(self,x,y,w,h); o.title=title o.click=fn return o end
    local p=T.playerNew()
    Banner.countdown(p,15,1)
    local shown=Banner.shown()
    assert(shown.kind=="countdown" and shown.text:find("15 seconds",1,true) and shown.text:find("log off",1,true),shown.text)
    Banner.countdown(p,1,.07)
    assert(Banner.shown().text:find("1 second ",1,true),"singular")
    Banner.hide(); assert(Banner.kind()==nil)
    local files={}
    function getFileWriter(n) local t={} return {write=function(_,x) t[#t+1]=x end,close=function() files[n]=table.concat(t) end} end
    function getFileReader(n) local t=files[n] if not t or t=="" then return nil end local l={} for x in t:gmatch("([^\n]*)\n") do l[#l+1]=x end local i=0 return {readLine=function() i=i+1 return l[i] end,close=function() end} end
    Shelter.saveNote({at="14:32",why="zombies came close",doing="practising Reloading"})
    Shelter.onStart(); Shelter.poll(p)
    assert(Banner.kind()=="note" and Banner.shown().text=="Logged off at 14:32: zombies came close while you were away, practising Reloading.",Banner.shown() and Banner.shown().text)
    Banner.hide(); Shelter.onStart(); Shelter.poll(p)
    assert(Banner.kind()==nil,"read once")
end
passed("banner and load note")
print("SHELTER PASS")
