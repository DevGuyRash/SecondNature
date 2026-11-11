local JobBoundary=require "KnoxAtlas/JobBoundary"
local check=JobBoundary.check
local Source=require "KnoxAtlas/NativeRoadSource"
local Versions=require "KnoxAtlas/GeometryVersions"
local store=require "KnoxAtlas/NativeRoadCacheData/Metadata"
local kinds={"numbers","strings","points","claims","claimLists","roads","nodes","edges","edgeLists","numberLists","segmentLists","roadLists","spatial","roadSpatial","nodeKeys","extraCuts","cutPatterns","earlierPairs","roadOrder"}
check(store.schema==1 and store.wordBytes==3 and store.partCount<=64,"Unsupported owned native road dataset")
for index=1,store.partCount do
    local part=require("KnoxAtlas/NativeRoadCacheData/Part"..string.format("%02d",index))
    for _,kind in ipairs(kinds) do
        local rows=part[kind]
        if rows then
            local target=store.sections[kind].blocks or {};store.sections[kind].blocks=target
            for _,row in ipairs(rows) do target[row[1]]=row[2] end
            part[kind]=nil
        end
    end
end
local Builtin={}
function Builtin.lookup(record,identity)
    if store.sourceAlgorithm~=Versions.source or store.graphAlgorithm~=Versions.graph then return nil end
    if not Source.owns(record,identity) or record.build~=store.source.build then return nil end
    if record.complete then
        if record.rawSignature~=store.source.rawSignature then return nil end
    elseif record.navSignature~=store.source.navSignature then return nil end
    if #record.maps~=#store.source.maps then return nil end
    local expected={};for _,name in ipairs(store.source.maps) do expected[name]=true end
    for _,name in ipairs(record.maps) do if not expected[name] then return nil end;expected[name]=nil end
    return store
end
function Builtin.owns(value)return value==store end
return Builtin
