local Scheduler=require "KnoxAtlas/Scheduler"
local Text=require "KnoxAtlas/Text"
local function finish(job)
    for _=1,100000 do
        local state=job.step(17)
        assert(not state.error,state.error)
        if state.done then return assert(state.result) end
    end
    error("The native pattern ownership discriminator exceeded its bound")
end
local function exercise()
    local witness={version="native-operation-owner",backing=string.rep("x",1048576)}
    probeWatch(witness)
    local result=finish(Scheduler.job("native-operation-owner",1,"fixed",function()
        assert(Text.toBytes("Needle label",2048)=="Needle label")
        return witness
    end))
    assert(result==witness)
end
exercise()
assert(finish(Scheduler.job("source-free-followup",1,"fixed",function()
    assert(("barrier"):byte(1)==98)
    return true
end))==true)
local live=probeLive()
print("NATIVE_OPERATION_RETAINED",live)
assert(live==0,"A completed native operation must release the source witness")
return "PASS native operation retirement"
