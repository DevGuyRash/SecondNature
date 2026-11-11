if not loadfile or not package then
    print("UNAVAILABLE observer fixture loading in this runtime")
    return
end

local root=(arg and arg[0] or ""):match("^(.*)/tests/domain/observer.lua$") or "."
local previousPath=package.path
package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
local Scheduler=require "KnoxAtlas/Scheduler"
local tick
local now=0
getTimestampMs=function() return now end
Events={OnTickEvenPaused={Add=function(callback) tick=callback end}}
local files={}
getFileWriter=function(path)
    return {write=function(_,text) files[path]=text end,close=function() end}
end
local app={scheduler=Scheduler.new(function() return now end),catalog={ids={}},queryText="Hammer",results={}}
KnoxAtlas={getApp=function() return app end}
local fixture=root.."/tests/live/fixtures/AtlasVerify/42/media/lua/client/"
local observer=assert(loadfile(fixture.."AtlasVerify.lua"))
local Subject=assert(loadfile(fixture.."AtlasVerifySubject.lua"))()
local previousRequire=require
require=function(name)
    if name=="AtlasVerifySubject" then return Subject end
    return previousRequire(name)
end
local loaded,failure=pcall(observer)
require=previousRequire
package.path=previousPath
assert(loaded,failure)
tick()

local partial={rows={{id="item:Base.Hammer"}},total=1}
local final={rows={{id="item:Base.Hammer"}},total=1,unknown=0}
local progressed,completed,steps=0,0,0
app.scheduler:submit({key="search",priority=2,stepBudget=1,step=function(budget,deadline)
    assert(budget==1 and deadline and deadline.deadline==now+1,"observer must forward the production deadline")
    steps=steps+1
    if steps==1 then return {done=false,result=partial} end
    return {done=true,result=final}
end},function(value,failure)
    assert(value==final and failure==nil)
    completed=completed+1; app.results=value
end,function(value,state)
    assert(value==partial and state.done==false)
    progressed=progressed+1; app.results=value
end)
app.scheduler:tick(1,1)
assert(progressed==1 and completed==0 and app.results==partial,"observer must preserve first-result publication")
app.scheduler:tick(1,1)
assert(progressed==1 and completed==1 and app.results==final,"observer must preserve completion publication")
assert(files["AtlasVerify/search-timing.json"],"the transparent observer still writes evidence")

local backgroundProgress=0
app.scheduler:submit({key="background",priority=5,stepBudget=1,step=function(_,deadline)
    assert(deadline and deadline.deadline==now+1)
    return {done=false,result="pending"}
end},nil,function(value) assert(value=="pending"); backgroundProgress=backgroundProgress+1 end)
app.scheduler:tick(1,1)
assert(backgroundProgress==1,"nonsearch progress callbacks must survive instrumentation")
app.scheduler:shutdown()
print("PASS observer preserves search deadlines, partial results, completion, and background progress")
