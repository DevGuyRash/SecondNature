local NativeIds=require "KnoxAtlas/NativeIds"
local Scheduler=require "KnoxAtlas/Scheduler"

assert(type(probeSameReference)=="function" and type(probeFreshString)=="function",
    "The native runner must expose direct Java reference comparison and independent String allocation")
local first=probeFreshString("equal fixture value")
local second=probeFreshString("equal fixture value")
assert(first==second and probeSameReference(first,first) and not probeSameReference(first,second),
    "The identity control must distinguish equal, separately allocated Java Strings")
assert(not probeSameReference(first,probeFreshString("different fixture value")),
    "The identity control must reject a different String")

local function columns(data)
    return {data.slots,data.buildings.chunks,data.buildings.offsets,data.rooms.chunks,data.rooms.offsets}
end

local function tables(data)
    return {data,data.slots,data.buildings,data.buildings.chunks,data.buildings.offsets,
        data.rooms,data.rooms.chunks,data.rooms.offsets}
end

local function build(spec,expected)
    local builder=NativeIds.builder(spec.mapId,expected or #spec.buildings+#spec.rooms)
    for _,suffix in ipairs(spec.buildings) do builder.building("building:"..spec.mapId..":"..suffix) end
    for _,suffix in ipairs(spec.rooms) do builder.room("room:"..spec.mapId..":"..suffix) end
    local data=builder.finish()
    for _,column in ipairs(columns(data)) do
        for key,value in pairs(column) do column[key]=probeFreshString(value) end
    end
    return data
end

local function snapshot(data)
    local values={}
    for index,column in ipairs(columns(data)) do
        values[index]={}
        for key,value in pairs(column) do values[index][key]=value end
    end
    return {tables=tables(data),values=values,version=data.version,mapId=data.mapId,
        capacity=data.capacity,buildings=data.buildings.count,rooms=data.rooms.count,
        maxInsertProbes=data.maxInsertProbes}
end

local function preserved(data,before,keepReferences)
    for index,value in ipairs(tables(data)) do
        assert(value==before.tables[index],"Reuse must preserve every identity storage table")
    end
    assert(data.version==before.version and data.mapId==before.mapId and data.capacity==before.capacity
        and data.buildings.count==before.buildings and data.rooms.count==before.rooms
        and data.maxInsertProbes==before.maxInsertProbes,"Reuse must preserve identity storage metadata")
    for index,column in ipairs(columns(data)) do
        local count=0
        local expectedCount=0
        for key,value in pairs(column) do
            count=count+1
            assert(value==before.values[index][key],"Reuse must preserve every encoded value and sparse key")
            if keepReferences then
                assert(probeSameReference(value,before.values[index][key]),"An untouched column must keep its String references")
            end
        end
        for key,value in pairs(before.values[index]) do
            expectedCount=expectedCount+1
            assert(column[key]==value,"Reuse must preserve every original sparse key")
        end
        assert(count==expectedCount,"Reuse must preserve exact sparse column membership")
    end
end

local function distinct(a,b)
    local other=tables(b)
    for index,value in ipairs(tables(a)) do
        assert(value~=other[index],"Two versions must retain distinct identity storage and column tables")
    end
end

local function checkIds(data,spec)
    for index,suffix in ipairs(spec.buildings) do
        local id="building:"..spec.mapId..":"..suffix
        assert(NativeIds.idAt(data,false,index)==id,"Building enumeration must match the independent fixture order")
        assert(NativeIds.find(data,id)==index*2,"Building lookup must return the fixture's exact ordinal reference")
    end
    for index,suffix in ipairs(spec.rooms) do
        local id="room:"..spec.mapId..":"..suffix
        assert(NativeIds.idAt(data,true,index)==id,"Room enumeration must match the independent fixture order")
        assert(NativeIds.find(data,id)==index*2+1,"Room lookup must return the fixture's exact ordinal reference")
    end
    assert(NativeIds.idAt(data,false,0)==nil and NativeIds.idAt(data,false,#spec.buildings+1)==nil
        and NativeIds.idAt(data,true,0)==nil and NativeIds.idAt(data,true,#spec.rooms+1)==nil,
        "Enumeration must reject indices outside each fixture stream")
    assert(NativeIds.find(data,"building:"..spec.mapId..":999999")==nil
        and NativeIds.find(data,"room:"..spec.mapId..":999999")==nil
        and NativeIds.find(data,"building:other-map:"..spec.buildings[1])==nil
        and NativeIds.find(data,false)==nil,"Lookup must reject absent, wrong-map, and non-String IDs")
end

local function independentEqualColumns(current,prior)
    local previous=columns(prior)
    for index,column in ipairs(columns(current)) do
        for key,value in pairs(column) do
            assert(value==previous[index][key] and not probeSameReference(value,previous[index][key]),
                "Equal fixture columns must start as separately allocated Java Strings")
        end
    end
end

local function sharedColumns(current,prior)
    local previous=columns(prior)
    for index,column in ipairs(columns(current)) do
        for key,value in pairs(column) do
            assert(probeSameReference(value,previous[index][key]),
                "Completed reuse must share every equal column String with the prior version")
        end
    end
end

local tailSpec={mapId="reuse-fixture",buildings={},rooms={}}
for index=1,129 do
    tailSpec.buildings[index]=tostring(1000+index)
    tailSpec.rooms[index]=tostring(2000+index)
end
local prior=build(tailSpec)
local priorBefore=snapshot(prior)
local current=build(tailSpec)
local currentBefore=snapshot(current)
distinct(current,prior)
checkIds(prior,tailSpec)
checkIds(current,tailSpec)
independentEqualColumns(current,prior)
NativeIds.reuseEqualColumns(current,nil,function() error("No hint must require no comparison scan") end)
preserved(current,currentBefore,true)
NativeIds.reuseEqualColumns(current,prior)
sharedColumns(current,prior)
preserved(current,currentBefore,false)
preserved(prior,priorBefore,true)
distinct(current,prior)
checkIds(current,tailSpec)
checkIds(prior,tailSpec)
assert(current.buildings.chunks[2] and current.rooms.chunks[2],"The fixture must include both partial tail chunks")
print("PASS equal values become identical Java String references across all five columns, with separate tables and exact 129-ID stream tails")

local function rejectHint(hint)
    local value=build(tailSpec)
    local before=snapshot(value)
    NativeIds.reuseEqualColumns(value,hint,function() error("An incompatible hint must require no comparison scan") end)
    preserved(value,before,true)
    checkIds(value,tailSpec)
end
rejectHint(false)
local version=prior.version
prior.version=version+1
rejectHint(prior)
prior.version=version
local mapId=prior.mapId
prior.mapId="other-map"
rejectHint(prior)
prior.mapId=mapId
local offsets=prior.rooms.offsets
prior.rooms.offsets=false
rejectHint(prior)
prior.rooms.offsets=offsets
preserved(prior,priorBefore,true)
print("PASS absent, incompatible map, incompatible version, and malformed hints preserve independently allocated input values")

local changedSpec={mapId=tailSpec.mapId,buildings={},rooms={}}
for index=1,129 do
    changedSpec.buildings[index]=tailSpec.buildings[index]
    changedSpec.rooms[index]=tailSpec.rooms[index]
end
changedSpec.buildings[129]="9129"
changedSpec.rooms[129]="8129"
local changed=build(changedSpec)
local changedBefore=snapshot(changed)
NativeIds.reuseEqualColumns(changed,prior)
assert(probeSameReference(changed.buildings.chunks[1],prior.buildings.chunks[1])
    and probeSameReference(changed.rooms.chunks[1],prior.rooms.chunks[1]),"Unchanged full ID chunks must share")
assert(probeSameReference(changed.buildings.chunks[2],changedBefore.values[2][2])
    and probeSameReference(changed.rooms.chunks[2],changedBefore.values[4][2]),"Changed tail ID chunks must keep their current references")
assert(not probeSameReference(changed.buildings.chunks[2],prior.buildings.chunks[2])
    and not probeSameReference(changed.rooms.chunks[2],prior.rooms.chunks[2]),"Changed IDs must never reuse a prior ID chunk")
for _,room in ipairs({false,true}) do
    local stream=room and changed.rooms or changed.buildings
    local old=room and prior.rooms or prior.buildings
    assert(probeSameReference(stream.offsets[1],old.offsets[1]) and probeSameReference(stream.offsets[2],old.offsets[2]),
        "Unchanged offsets must share even when the tail IDs differ")
end
preserved(changed,changedBefore,false)
preserved(prior,priorBefore,true)
distinct(changed,prior)
checkIds(changed,changedSpec)
checkIds(prior,tailSpec)
assert(NativeIds.find(changed,"building:reuse-fixture:1129")==nil
    and NativeIds.find(changed,"room:reuse-fixture:2129")==nil,"Changed tail IDs must remove only their previous lookup identities")
print("PASS partial equality shares unchanged chunks and offsets while changed IDs retain exact current lookups")

local sparseSpec={mapId="sparse-fixture",buildings={"65","193"},rooms={}}
local sparsePrior=build(sparseSpec)
local sparse=build(sparseSpec)
local sparsePriorBefore=snapshot(sparsePrior)
local sparseBefore=snapshot(sparse)
assert(sparse.slots[1]==nil and sparse.slots[2]~=nil,"The collision fixture must have an absent first slot chunk")
independentEqualColumns(sparse,sparsePrior)
NativeIds.reuseEqualColumns(sparse,sparsePrior)
sharedColumns(sparse,sparsePrior)
assert(sparse.slots[1]==nil and probeSameReference(sparse.slots[2],sparsePrior.slots[2]),
    "A hole before an occupied slot chunk must not hide that chunk from reuse")
assert(NativeIds.find(sparse,"building:sparse-fixture:321")==nil,
    "A missing ID in the fixture's 65, 193, 321 collision chain must remain absent")
checkIds(sparse,sparseSpec)
preserved(sparse,sparseBefore,false)
preserved(sparsePrior,sparsePriorBefore,true)
distinct(sparse,sparsePrior)

local wider=build(sparseSpec,1000)
local widerBefore=snapshot(wider)
assert(wider.capacity~=sparsePrior.capacity,"The capacity fixture must use different index capacities")
NativeIds.reuseEqualColumns(wider,sparsePrior)
assert(probeSameReference(wider.buildings.chunks[1],sparsePrior.buildings.chunks[1])
    and probeSameReference(wider.buildings.offsets[1],sparsePrior.buildings.offsets[1]),
    "Equal ID streams must share without replacing the current index capacity")
preserved(wider,widerBefore,false)
preserved(sparsePrior,sparsePriorBefore,true)
distinct(wider,sparsePrior)
checkIds(wider,sparseSpec)
print("PASS sparse slot chunks, collision-chain misses, and changed capacity preserve exact current lookups")

local orderPriorSpec={mapId="order-fixture",buildings={"65","193","321"},rooms={"88","216"}}
local orderSpec={mapId="order-fixture",buildings={"321","193","65"},rooms={"216","88"}}
local orderPrior=build(orderPriorSpec)
local reordered=build(orderSpec)
local orderPriorBefore=snapshot(orderPrior)
local reorderedBefore=snapshot(reordered)
assert(reordered.slots[2]==orderPrior.slots[2] and not probeSameReference(reordered.slots[2],orderPrior.slots[2]),
    "The reordered collision fixture must start with independent equal slot Strings")
NativeIds.reuseEqualColumns(reordered,orderPrior)
assert(probeSameReference(reordered.slots[2],orderPrior.slots[2]),
    "Equal slot Strings may share while the current ID ordinal order remains independent")
assert(probeSameReference(reordered.buildings.chunks[1],reorderedBefore.values[2][1])
    and probeSameReference(reordered.rooms.chunks[1],reorderedBefore.values[4][1]),
    "Reordered ID chunks must keep their current references")
preserved(reordered,reorderedBefore,false)
preserved(orderPrior,orderPriorBefore,true)
distinct(reordered,orderPrior)
checkIds(reordered,orderSpec)
checkIds(orderPrior,orderPriorSpec)
print("PASS reordered building and room IDs preserve both versions while equal collision slots share")

local yielding=build(tailSpec)
local yieldingBefore=snapshot(yielding)
local job=Scheduler.job("identity-reuse",5,"fixture",function(pulse)
    NativeIds.reuseEqualColumns(yielding,prior,pulse)
    return yielding
end)
local state=job.step(1)
assert(not state.done,"Reuse must yield at its comparison pulse through the native generic loop")
preserved(yielding,yieldingBefore,false)
preserved(prior,priorBefore,true)
checkIds(yielding,tailSpec)
local steps=0
while not state.done and steps<100 do state=job.step(1);steps=steps+1 end
assert(state.done and not state.error and state.result==yielding,"A yielded reuse pass must resume to its exact current storage")
sharedColumns(yielding,prior)
preserved(yielding,yieldingBefore,false)
preserved(prior,priorBefore,true)
distinct(yielding,prior)
checkIds(yielding,tailSpec)

local cancelled=build(tailSpec)
local cancelledBefore=snapshot(cancelled)
local cancelledJob=Scheduler.job("cancelled-identity-reuse",5,"fixture",function(pulse)
    NativeIds.reuseEqualColumns(cancelled,prior,pulse)
    return cancelled
end)
assert(not cancelledJob.step(1).done,"The cancellation fixture must stop inside reuse")
cancelledJob.cancel()
local stopped=cancelledJob.step(1)
assert(stopped.done and stopped.error=="Cancelled" and stopped.result==nil,"Cancellation must not publish partially reused storage")
preserved(cancelled,cancelledBefore,false)
preserved(prior,priorBefore,true)
distinct(cancelled,prior)
checkIds(cancelled,tailSpec)
checkIds(prior,tailSpec)

local interrupted=build(tailSpec)
local interruptedBefore=snapshot(interrupted)
local pulses=0
local ok,failure=pcall(NativeIds.reuseEqualColumns,interrupted,prior,function()
    pulses=pulses+1
    if pulses==2 then error("fixture reuse interruption") end
end)
assert(not ok and tostring(failure):find("fixture reuse interruption",1,true),"A comparison failure must reach its caller")
preserved(interrupted,interruptedBefore,false)
preserved(prior,priorBefore,true)
distinct(interrupted,prior)
checkIds(interrupted,tailSpec)
checkIds(prior,tailSpec)
print("PASS native yield and resume, cancellation, and comparison failure preserve input values and independently usable old storage")
return "PASS native identity reuse contract with direct Java String identity evidence"
