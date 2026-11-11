local Fixture=dofile("tests/support/learning_fixture.lua")
local Remaining={}
local ordinal=0
local function copy(value)
    if type(value)~="table" then return value end
    local result={}
    for key,item in pairs(value) do result[key]=copy(item) end
    return result
end
function Remaining.fullSample(value)
    local sample=copy(value)
    assert(sample.nativeIdentityToken~=nil,"the synthetic caller declares its exact binding token")
    assert(type(sample.worldClockGeneration)=="number","the synthetic caller declares its actual clock epoch")
    sample.runtimeLane=sample.runtimeLane or "sp"
    sample.selectionPolicy=sample.selectionPolicy or "ordinary_gameplay"
    sample.definitionSignature=sample.definitionSignature or "remaining-fixture-definitions-v239"
    sample.buildingClusterId=sample.buildingClusterId or "ui-building-1"
    ordinal=ordinal+2
    sample.capture={quality="raw_getTimestampMs",rawMs=sample.sessionMs+1000,gameHours=sample.gameHours,
        ordinal=ordinal,paused=false,sessionId=sample.sessionId,sessionMs=sample.sessionMs,
        worldClockGeneration=sample.worldClockGeneration}
    return sample
end
Remaining.reserve=Fixture.reserve
Remaining.accept=Fixture.accept
return Remaining
