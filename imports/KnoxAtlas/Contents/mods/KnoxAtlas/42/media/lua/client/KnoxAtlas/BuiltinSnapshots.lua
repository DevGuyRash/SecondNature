local Json=require "KnoxAtlas/Json"
local Catalog=require "KnoxAtlas/Catalog"
local Data=require "KnoxAtlas/CatalogData"
local Packs=require "KnoxAtlas/Packs"
local metadata=require "KnoxAtlas/BuiltinSnapshotsData/Metadata"
local parts={require "KnoxAtlas/BuiltinSnapshotsData/Part01",require "KnoxAtlas/BuiltinSnapshotsData/Part02",
    require "KnoxAtlas/BuiltinSnapshotsData/Part03",require "KnoxAtlas/BuiltinSnapshotsData/Part04",
    require "KnoxAtlas/BuiltinSnapshotsData/Part05"}
local BuiltinSnapshots={}

local function restore(chunk)
    for _,path in ipairs(chunk.arrays) do
        local value=chunk.data
        for _,key in ipairs(path) do value=value[key] end
        Json.array(value)
    end
    chunk.arrays=nil
    return chunk.data
end

local bundle=restore(metadata)
local identity,cache=bundle.identity,bundle.cache
cache.relationData.nodeColumns={count=0}
for _,part in ipairs(parts) do
    local data=restore(part)
    for _,record in ipairs(data.records) do cache.records[#cache.records+1]=record end
    for _,value in ipairs(data.scalars) do cache.relationData.scalars[#cache.relationData.scalars+1]=value end
    local columns=cache.relationData.nodeColumns
    columns[#columns+1]=data.nodeColumn
    data.nodeColumn.first=columns.count+1
    columns.count=columns.count+(#data.nodeColumn.offsets/4-1)
    data.nodeColumn.last=columns.count
    data.records=nil;data.scalars=nil;data.nodeColumn=nil
end

Data.owned(cache.relationData)

function BuiltinSnapshots.lookup(manifest)
    if type(manifest)~="table" or manifest.modId~=identity.modId or manifest.providerId~=identity.providerId
        or manifest.sourceId~=identity.providerId or manifest.datasetVersion~=identity.datasetVersion
        or manifest.manifestChecksum~=identity.manifestChecksum then return nil end
    return cache
end

local function completeAtModuleLoad(job)
    while true do
        local state=job.step(100000)
        if state.done then
            if state.error then return nil end
            return state.result
        end
    end
end

local preparedSource,prepared
local activated=completeAtModuleLoad(Packs.refreshJob({cache.manifest},{[identity.providerId]=cache},
    {enabled=true,reason="manual",nowMs=0,build=cache.manifest.compatibility.builds[1],mapId="unknown",activeMaps={},
        builtinSnapshot=BuiltinSnapshots.lookup,config={[identity.providerId]={enabled=true,policy="manual"}}}))
if activated and #activated.partitions==1 then
    preparedSource=activated.partitions[1]
    preparedSource.manifest.sourceClass="game_snapshot"
    prepared=completeAtModuleLoad(Catalog.buildJob({preparedSource},nil,
        {metadataMiB=96,textBytes=2048,byteAllowance=80*1048576}))
end

function BuiltinSnapshots.preparedCatalog(partition,options)
    if not prepared or type(partition)~="table" or type(options)~="table"
        or options.metadataMiB~=96 or options.textBytes~=2048
        or options.byteAllowance~=nil and options.byteAllowance~=80*1048576
        or BuiltinSnapshots.lookup(partition.manifest)~=cache
        or partition.sourceId~=preparedSource.sourceId or partition.signature~=preparedSource.signature
        or partition.records~=preparedSource.records or partition.relationData~=preparedSource.relationData
        or #(partition.relations or {})>0 or partition.relationFilter~=nil then return nil end
    if Catalog.partitionSignature(partition)~=prepared._partitions[preparedSource.sourceId].signature then return nil end
    return prepared
end

return BuiltinSnapshots
