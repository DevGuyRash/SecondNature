-- The log as a reader gets it: the file's own text after real scheduler runs.
SecondNatureContractHarnessOnly=true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly=nil
local T,C,Q=SecondNatureTest,SecondNatureTest.controller,ISTimedActionQueue
local Core=require "SecondNature/Core/Runtime/Log"
local log=Core.module("autopilot"); log:setLevel("detailed")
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
local function text() Core.flush(); return files[log:path()] or "" end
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

Core.session("Second Nature 9.9 | Lifestyle 0.4.0.3")
local p=T.playerNew(); p.sitting=true
p.values.THIRST,p.thirstMoodle=.3,1
local shelf=T.container(1,0); p.nearby={shelf}
local bottle=T.add(shelf,T.water())
assert(C.start(p,"meditation",true))
for _=1,30 do step(p); if queue(p)[1] and queue(p)[1].Type~="Meditation" then queue(p)[1]:perform() end end
need("^Second Nature log autopilot","Second Nature 9.9","Lifestyle 0.4.0.3")
need(" job%.start ","mode=meditation","collect=true","scout=","radius=","policy=","trace=")
need(" phase ","from=starting","to=collecting","message=")
need(" supply%.choice%.water ","chosen=","utility=","candidates=1","nearby")
need(" loan%.borrow ","item=","from=")
need(" queue ","phase=drinking","actions=")
local done=need(" action%.done ","drink","needsAtStart=","needsNow=")
assert(done:find("thirst:0.3",1,true),"Before and after in one line")
need(" supply%.intake%-result ","thirstBefore=0.3","stat-improved")
need(" loan%.settled ")
need(" schedule ","mode=meditation","next=","yogaGate=","meditationGate=")
need(" heartbeat ","phase=","tally=","me={at=")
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
for _=1,500 do log:event("loop.test",{"n",1},p) end
T.now=T.now+11000
log:event("loop.test",{"n",2},p)
local body=text():sub(before+1)
local _,lines=body:gsub("loop%.test [^\n]* n=1","")
assert(lines==60 and body:find("log%.suppressed event=loop%.test lines=440"),lines)
passed("a runaway event is capped and counted")

-- Identical decisions are not repeated; the change reports how long it held.
before=#text()
for _=1,20 do T.now=T.now+100; log:change("same.test","a",{"v","a"},p) end
log:change("same.test","b",{"v","b"},p)
body=text():sub(before+1)
local _,repeats=body:gsub("same%.test","")
assert(repeats==2 and body:find("heldMs=2000 evaluations=20 v=b") or body:find("heldMs=1900 evaluations=20 v=b"),body)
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
-- A job is one trace: its lines carry the trace id of the job and the stop closes it.
do
    local job=need(" job%.start ","trace=")
    local id=job:match("trace=(i%d+)")
    assert(text():find("trace%.finish[^\n]* trace="..id.." intent=job outcome=%S+"),"the job's trace is closed")
    passed("a job's lines share one trace id that its end closes")
end

-- Two survivors never end up in one report.
do
    local two=T.playerNew(); function two:getPlayerNum() return 1 end
    log:event("mine.test",nil,p); log:event("theirs.test",nil,two)
    local mine=table.concat(log:recent(50,nil,p),"\n")
    assert(mine:find("mine.test",1,true) and not mine:find("theirs.test",1,true))
    assert(table.concat(log:recent(50,nil,two)):find("theirs.test",1,true))
    passed("reports are per survivor")
end

-- A job's end (a death included) is on disk at once, without waiting for the batch: a crash or a quit
-- without saving must not take it with it.
do
    local dying=T.playerNew(); dying.sitting=true
    assert(C.start(dying,"meditation",true))
    log:event("pending.test",nil,dying)
    C.stop(dying,"Stopped because the survivor died.","died")
    assert((files[log:path()] or ""):find("job.stop",1,true) and files[log:path()]:find("pending.test",1,true),
        "the job's end and what was pending before it are written without a flush call")
    passed("a job's end is written at once")
end
print=realPrint
print("LOG PASS")
