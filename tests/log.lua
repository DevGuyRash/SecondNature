-- The log as a reader gets it: the file's own text after real scheduler runs.
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil
local T,C,Q=SecondNatureTest,SecondNatureTest.controller,ISTimedActionQueue
local Log=require "SecondNature/Autopilot/Log"
local files,console,writes={},{},{}
function getFileReader(name)
    if not files[name] then return nil end
    local text=files[name]
    return {readLine=function() return text:match("^[^\n]*") end,close=function() end}
end
function getFileWriter(name,_,append)
    if not append then files[name]="" end
    return {write=function(_,text)
        files[name]=(files[name] or "")..text
        writes[name]=(writes[name] or 0)+1
    end,close=function() end}
end
local realPrint=print
print=function(line) console[#console+1]=tostring(line) end
local function passed(text) realPrint("PASS "..text) end
local function queue(p) return Q.getTimedActionQueue(p).queue end
local function step(p,n) for _=1,n or 1 do T.now=T.now+250; C.update(p) end end
local function text() Log.flush(); return files[Log.fileName()] or "" end
local function need(pattern,...)
    local nearest
    for row in text():gmatch("[^\n]+") do
        if row:find(pattern) then
            local all=true
            for _,wanted in ipairs({...}) do if not row:find(wanted,1,true) then all=false end end
            if all then return row end
            nearest=row
        end
    end
    error("no "..pattern.." with "..table.concat({...}," ").."; nearest: "..tostring(nearest),2)
end

Log.start("9.9","0.4.0.3")
local p=T.playerNew(); p.sitting=true
p.values.THIRST,p.thirstMoodle=.3,1
local shelf=T.container(1,0); p.nearby={shelf}
local bottle=T.add(shelf,T.water())
assert(C.start(p,"meditation",true))
for _=1,30 do step(p); if queue(p)[1] and queue(p)[1].Type~="Meditation" then queue(p)[1]:perform() end end
need("^Second Nature 9%.9","Lifestyle 0.4.0.3")
need(" job%.start ","mode=meditation","collect=true","scout=","radius=","policy=","me=","thirst:0.3")
need(" phase ","from=starting","to=collecting","message=")
need(" supply%.choice%.water ","chosen=","utility=","candidates=1","nearby")
need(" loan%.borrow ","item=","from=")
need(" queue ","phase=drinking","actions=")
local done=need(" action%.done ","drink","needsAtStart=","needsNow=")
assert(done:find("thirst:0.3",1,true),"Before and after in one line")
need(" supply%.intake%-result ","thirstBefore=0.3","stat-improved")
need(" loan%.settled ")
need(" schedule ","mode=meditation","next=","yogaGate=","meditationGate=")
need(" heartbeat ","phase=","tally=","queue:[")
passed("one drink can be followed from the decision through the borrowed item to the measured relief")

local yieldTo=T.action(p,"SomeoneElsesWork")
Q.add(yieldTo); step(p,2); yieldTo:perform(); step(p,10)
need(" yield ","cause=current-action","SomeoneElsesWork")
need(" resume ","waitedMs=")
need(" action%.stopped ","Meditation","by=secondnature-release","ranMs=")
C.stop(p,"You stopped Second Nature.")
need(" job%.stop ","reason=","tally=","yields:1")
passed("who interrupted, what it was doing, and how the job ended")

-- Nothing known, nothing found: say what was considered and why each failed.
local t=T.playerNew(); t.sitting=true; t.values.THIRST,t.thirstMoodle=.3,1
T.add(t.inventory,T.water()); t.refuseCare=true
assert(C.start(t,"meditation",false))
for _=1,40 do step(t); if queue(t)[1] and queue(t)[1].Type=="drink" then queue(t)[1]:perform() end end
assert(text():find("no%-relief%-last%-time"),"Say why the only bottle is not chosen again")
need(" care ","outcome=","waterLevel=1")
C.stop(t)
passed("an unused supply is logged with the reason it was passed over")

-- Refusals are events too.
ZenWellnessContextMenu.Options.Kept,ZenWellnessContextMenu.Options.Yoga=ZenWellnessContextMenu.Options.Yoga,nil
assert(not C.start(t,"yoga",false))
ZenWellnessContextMenu.Options.Yoga=ZenWellnessContextMenu.Options.Kept
need(" job%.refused ","mode=yoga","reason=")
passed("a job that would not start says why")

-- The console carries only what matters when there is no file to look at.
local noisy=0
for _,row in ipairs(console) do if row:find("[SecondNature]",1,true) and not row:find("job.",1,true) then noisy=noisy+1 end end
assert(noisy==0,"Unexpected console chatter")
passed("console.txt gets job boundaries, not the running commentary")

-- A loop is visible without drowning the file.
local before=#text()
for _=1,500 do Log.event(p,"loop.test","n",1) end
T.now=T.now+11000
Log.event(p,"loop.test","n",2)
local body=text():sub(before+1)
local _,lines=body:gsub("loop%.test n=1","")
assert(lines==60 and body:find("log%.suppressed event=loop%.test lines=440"),lines)
passed("a runaway event is capped and counted")

-- Identical decisions are not repeated; the change reports how long it held.
before=#text()
for _=1,20 do T.now=T.now+100; Log.change(p,"same.test","a","v","a") end
Log.change(p,"same.test","b","v","b")
body=text():sub(before+1)
local _,repeats=body:gsub("same%.test","")
assert(repeats==2 and body:find("v=b heldMs=2000 evaluations=20") or body:find("v=b heldMs=1900 evaluations=20"),body)
passed("an unchanged decision is one line")

-- An item that cannot be returned is one line, not one per tick.
before=#text()
local holder=T.playerNew(); holder.sitting=true; holder.values.THIRST,holder.thirstMoodle=.3,1
local box=T.container(1,0); T.add(box,T.water()); holder.nearby={box}
assert(C.start(holder,"meditation",true))
for _=1,12 do step(holder); local head=queue(holder)[1]; if head and head.Type=="drink" then box.reject=true end; if head and head.Type~="Meditation" then head:perform() end end
assert(C.status(holder).pendingReturns==1)
C.stop(holder)
for _=1,200 do T.now=T.now+250; C.update(holder) end
body=text():sub(before+1)
local _,blocked=body:gsub(" loan%.blocked ","")
assert(blocked==1,blocked)
passed("a loan that cannot be returned is reported once")

-- Both job headlines and ordinary decisions in a quiet minute reach disk together.
Log.start("9.9","x")
local batchFile=Log.fileName()
local beforeWrites=writes[batchFile] or 0
local at=T.now
for i=1,10 do
    T.now=at+i*1000
    Log.headline(nil,"batch.test","i",i)
    Log.flushDue()
end
assert((writes[batchFile] or 0)==beforeWrites,"headlines wrote separately")
T.now=at+16000
Log.flushDue()
assert(writes[batchFile]==beforeWrites+1,"one write including the session header")
local i=0
for n in files[batchFile]:gmatch("batch%.test i=(%d+)") do i=i+1; assert(tonumber(n)==i) end
assert(i==10)
Log.flush(); Log.flushDue()
assert(writes[batchFile]==beforeWrites+1,"empty flush wrote again")
for n=1,200 do Log.detail(nil,"burst."..(n%4),"n",n) end
assert(writes[batchFile]==beforeWrites+2 and files[batchFile]:find("burst.0 n=200",1,true))
Log.detail(nil,"save.test")
Log.flush()
assert(writes[batchFile]==beforeWrites+3 and files[batchFile]:find("save.test",1,true))
passed("quiet minutes, bursts and saves write complete batches; empty flushes do no I/O")

-- Each new session uses the fixed five slots. A long session rolls on size as well.
local first=Log.fileName()
for session=1,7 do Log.start("9.9","x"); Log.event(p,"session.test","s",session); Log.flush() end
local names=0
for name in pairs(files) do if name:find("log%-%d") then names=names+1 end end
assert(names==5 and Log.fileName()~=first,names)
local full=Log.fileName()
local chunk=("z"):rep(2500)
for batch=1,40 do
    for n=1,60 do Log.detail(nil,"big.test","n",(batch-1)*60+n,"x",chunk) end
    T.now=T.now+11000
end
Log.flush()
local nextFile=Log.fileName()
assert(nextFile~=full)
local n=0
for _,file in ipairs({full,nextFile}) do
    assert(#files[file]<=4*1024*1024 and files[file]:find("^Second Nature 9%.9"))
    for id in files[file]:gmatch("big%.test n=(%d+)") do n=n+1; assert(tonumber(id)==n) end
end
assert(n==2400)
local previous=files[nextFile]
package.loaded["SecondNature/Autopilot/Log"]=nil
local restarted=require "SecondNature/Autopilot/Log"
restarted.start("fresh","none")
restarted.event(nil,"fresh.test")
restarted.flush()
assert(restarted.fileName()~=nextFile and files[nextFile]==previous)
assert(files[restarted.fileName()]:find("^Second Nature fresh") and files[restarted.fileName()]:find("fresh.test",1,true))
files["SecondNature/autopilot/log-index.txt"]="2.5\n"
restarted.start("fresh","none")
restarted.event(nil,"bad.index"); restarted.flush()
assert(restarted.fileName()=="SecondNature/autopilot/log-1.txt" and not files["SecondNature/autopilot/log-3.5.txt"])
passed("five bounded files keep whole ordered events across rollover and use the saved slot on restart")

-- A partial append leaves the file's size uncertain. Retry the batch in a new slot.
local goodWriter=getFileWriter
local attempts,closed=0,false
getFileWriter=function(name,create,append)
    assert(name==nextFile and append)
    local out=goodWriter(name,create,append)
    return {write=function(_,line)
        attempts=attempts+1
        out:write(line:sub(1,8))
        error("short write")
    end,close=function() closed=true; out:close() end}
end
Log.detail(nil,"retry.test")
Log.flush()
for n=1,200 do Log.detail(nil,"retry."..(n%4),"n",n); Log.flushDue() end
assert(attempts==1 and closed,"a failed writer must close and back off during the burst")
getFileWriter=goodWriter
T.now=T.now+15000
Log.flushDue()
assert(Log.fileName()~=nextFile and files[Log.fileName()]:find("retry.test",1,true))
assert(files[Log.fileName()]:find("retry.0 n=200",1,true))
passed("after a short write, new events wait for one retry in a fresh slot")

-- Off means off, and a missing file system never breaks a decision.
Log.setLevelSource(function() return Log.levels.off end)
local size=#text(); Log.event(p,"off.test"); Log.headline(p,"off.test"); assert(#text()==size)
Log.setLevelSource(function() return Log.levels.decisions end)
Log.event(p,"decision.test"); Log.detail(p,"detail.test"); Log.heartbeat(p)
assert(text():find("decision.test",1,true) and not text():find("detail.test",1,true))
Log.setLevelSource(function() return Log.levels.everything end)
getFileWriter=function() error("disk full") end
for _=1,3 do T.now=T.now+2000; Log.event(p,"failing.test") end
local broken={}
setmetatable(broken,{__index=function() return function() error("native refused") end end})
assert(type(require("SecondNature/Autopilot/Snapshot").item(broken))=="string")
passed("levels are honored and a failing file or object never reaches the caller")

-- Two survivors, and two sessions, never end up in one report.
local two=T.playerNew(); function two:getPlayerNum() return 1 end
Log.start("9.9","x")
Log.event(p,"mine.test"); Log.event(two,"theirs.test")
local mine=table.concat(Log.recent(p,50),"\n")
assert(mine:find("mine.test",1,true) and not mine:find("theirs.test",1,true) and not mine:find("failing.test",1,true))
assert(table.concat(Log.recent(two,50)):find("p1 job- theirs.test",1,true))
-- A write that fails once loses nothing.
local working=getFileWriter
getFileWriter=function() error("busy") end
T.now=T.now+2000; Log.event(p,"kept.test"); Log.flush()
getFileWriter=function(name,_,append)
    if not append then files[name]="" end
    return {write=function(_,s) files[name]=(files[name] or "")..s end,close=function() end}
end
Log.flush()
assert(files[Log.fileName()]:find("kept.test",1,true))
passed("reports are per survivor and per session, and a passing write failure loses nothing")

-- An error carries enough to fix it.
getFileWriter=function(name,_,append)
    if not append then files[name]="" end
    return {write=function(_,s) files[name]=(files[name] or "")..s end,close=function() end}
end
Log.start("9.9","x")
Log.error(p,"Controller.update","attempted index of nil","at line 5")
need(" error ","where=Controller.update","attempted index of nil","trace=","me=")
passed("errors record where, what, the trace and the survivor")
-- A job's end (a death included) and an error are on disk at once, without waiting for the batch:
-- a crash or a quit without saving must not take them with it.
local dying=T.playerNew(); dying.sitting=true
assert(C.start(dying,"meditation",true))
Log.event(dying,"pending.test")
C.stop(dying,"Stopped because the survivor died.","died")
assert((files[Log.fileName()] or ""):find("job.stop",1,true) and files[Log.fileName()]:find("pending.test",1,true),
    "the job's end and what was pending before it are written without a flush call")
Log.error(p,"Somewhere","broke")
assert(files[Log.fileName()]:find("where=Somewhere",1,true),"an error is written at once")
passed("a job's end and errors are written at once")
-- A session that starts while the disk refuses keeps the previous session's pending batch.
local healthy=getFileWriter
getFileWriter=function() error("disk full") end
T.now=T.now+2000; Log.event(p,"carried.test")
Log.start("9.9","next")
getFileWriter=healthy
Log.flush()
assert(files[Log.fileName()]:find("carried.test",1,true),"the batch the failed flush could not write is kept")
passed("a new session keeps a batch the disk refused")
print=realPrint
print("LOG PASS")
