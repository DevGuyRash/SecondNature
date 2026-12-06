-- Autopilot's rungs of the safety ladder: its table, the exposure classes and the note after a log-off. Expected cells are
-- the plan's table (docs/research/plan.md 4.4), written out by hand; the ladder's machinery (order, countdown, one rung at
-- a time) is tests/core/safety/ladder.lua; the end-to-end cases are in recovery_steward.lua.
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil
local T=SecondNatureTest
local Shelter,Presence,Registry,Runner=require "SecondNature/Autopilot/Shelter",SecondNatureTest.presence,require "SecondNature/Autopilot/Registry",require "SecondNature/Autopilot/Runner"
-- The core banner, recorded (its drawing is tests/core/ui/banner.lua).
local Banner={}
do
    local on
    function Banner.show(spec) on=spec end
    function Banner.hide() on=nil end
    function Banner.kind() return on and on.kind end
    function Banner.shown() return on and {kind=on.kind,title=on.title,text=on.text,fraction=on.fraction} end
    package.loaded["SecondNature/Core/UI/Banner"]=Banner
end
Shelter.install()
local O=require "SecondNature/Autopilot/Options"
local function passed(t) print("PASS "..t) end

-- The table: level, presence, exposure, setting -> act. A player who may be there ("unsure") is asked first: the ladder's
-- countdown comes before the rungs that ask (hide, log off).
do
    local asks={hide=true,logoff=true}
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
        local act=(c[2]=="unsure" and asks[d.act]) and "countdown" or d.act
        assert(act==c[5],table.concat(c," ").." -> "..act)
    end
    local function still(ms) return Shelter.decide({level="engaged",presence="away",exposure="still",setting="logoff",engagedMs=ms}).act end
    assert(still(2999)=="still" and still(3000)=="logoff","three seconds engaged")
    assert(Shelter.decide({level="wary",presence="away",exposure="outdoor",setting="hide",canHide=true}).act=="hide","hide first when a room is safe")
    assert(Shelter.decide({level="engaged",presence="unsure",exposure="still",setting="logoff",engagedMs=3000}).act=="logoff")
    assert(Shelter.decide({level="engaged",presence="away",exposure="outdoor",setting="logoff",fleeing=true}).act=="flee","chased on the way in: the way in is the way out")
end
passed("the ladder table")

-- "Fight or flee first" decides as Log off, and the ladder is told whether the work wants a fight-or-flee rung before it leaves.
do
    local Ladder=require "SecondNature/Core/Safety/Ladder"
    for _,c in ipairs({{"wary","moving","logoff"},{"engaged","outdoor","logoff"},{"engaged","still","still"},{"wary","still","still"}}) do
        local d=Shelter.decide({level=c[1],presence="away",exposure=c[2],setting="fight",engagedMs=c[2]=="still" and 0 or 5000,canHide=false})
        assert(d.act==c[3],"fight decides as log off: "..c[1].." "..c[2].." -> "..d.act)
    end
    local told
    Ladder.rung({id="test.fight",owner="test",order=Ladder.FIGHT,applies=function(r) told=r.defend return false end,act=function() return false end})
    local p=T.playerNew()
    Presence.pin(p,true); p.zombies=1
    local function state() return {active=true,mode="recovery",plan={current={id="walker"}}} end
    function getCore() return {quit=function() end} end
    function getPlayer() return p end
    function getFileWriter() return {write=function() end,close=function() end} end
    function getFileReader() return nil end
    O.dangerAway=function() return "fight" end
    Shelter.tick(p,state(),1000)
    assert(told==true,"the work's choice (fight) is passed to the ladder")
    Shelter.forget(p)
    O.dangerAway=function() return "logoff" end
    told=nil
    Shelter.tick(p,state(),2000)
    assert(told==false,"Log off: the ladder is told the work does not want the rung")
    O.dangerAway=nil
    Shelter.forget(p); Ladder.unrung("test.fight"); getCore=nil; getPlayer=nil
end
passed("fight or flee first")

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

-- The note a log-off leaves, shown once on the next load.
do
    local p=T.playerNew()
    local files={}
    function getFileWriter(n) local t={} return {write=function(_,x) t[#t+1]=x end,close=function() files[n]=table.concat(t) end} end
    function getFileReader(n) local t=files[n] if not t or t=="" then return nil end local l={} for x in t:gmatch("[^\n]+") do l[#l+1]=x end local i=0 return {readLine=function() i=i+1 return l[i] end,close=function() end} end
    Shelter.saveNote({at="14:32",why="zombies came close",doing="practising Reloading"})
    Shelter.onStart(); Shelter.poll(p)
    assert(Banner.kind()=="note" and Banner.shown().text=="Logged off at 14:32: zombies came close while you were away, practising Reloading.",Banner.shown() and Banner.shown().text)
    Banner.hide(); Shelter.onStart(); Shelter.poll(p)
    assert(Banner.kind()==nil,"read once")
end
passed("the load note")
print("SHELTER PASS")
