local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Routing=require "KnoxAtlas/Routing"
local Scheduler=require "KnoxAtlas/Scheduler"
local Json=require "KnoxAtlas/Json"
local p=function(x) return {x=x,y=0,z=0} end
local plan=assert(Routing.newPlan({{point=p(20)}},{mode="fixed",point=p(0)},{},{}))
local geometry={}
for i=1,2000 do geometry[i]=p(i/100) end
plan.roads={{id="dense-road",mode="must",direction="forward",fromStopId="origin",toStopId=plan.stops[1].id,
    anchor={entry=p(0),exit=p(20),geometry=geometry}}}
local before=assert(Json.encode(plan))
local calls=0
local task=Scheduler.job("validate-fixture",2,"fixture",function(pulse)
    local valid,failure=Routing.validatePlan(plan,function() calls=calls+1; pulse() end)
    assert(valid,failure); return valid
end)
assert(not task.step(1).done and calls==1,"Validation must yield at its first budget checkpoint")
local done=false
for i=1,100000 do
    local state=task.step(17)
    assert(not state.error,state.error)
    if state.done then assert(state.result); done=true; break end
end
assert(done and calls>2000,"Geometry and nested metadata participate in budgeted validation")
assert(assert(Json.encode(plan))==before,"Validation cannot mutate authored intent")
assert(Routing.validatePlan(plan),"The synchronous validation contract remains available")
print("PASS plan validation checkpoints cover nested data strings and road geometry")
return "PASS plan validation budget"
