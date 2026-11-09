local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end
if not io or not io.open then
    print("UNAVAILABLE shipped vanilla snapshot file reads in this runtime")
    return
end
local Packs=require "KnoxAtlas/Packs"
local function finish(job)
    for _=1,2000000 do
        local result=job.step(128)
        if result.done then assert(not result.error,result.error); return result.result end
    end
    error("Vanilla snapshot did not complete its bounded work")
end
local function read(_,path,limit)
    local file=io.open(root.."/Contents/mods/KnoxAtlas/42/"..path,"rb")
    if not file then return nil,"not_found" end
    local value=file:read((limit or 8388608)+1)
    file:close()
    if #value>(limit or 8388608) then return nil,"oversized" end
    return value
end
local discovery=finish(Packs.discoverJob({"KnoxAtlas"},read,"42.21"))
local manifest
for _,value in ipairs(discovery.manifests) do if value.providerId=="pz_base_42_21" then manifest=value end end
assert(manifest,"The built-in vanilla provider must pass real manifest discovery")
assert(manifest.sourceClass=="game_snapshot")
assert(manifest.lineageId=="theindiestone:projectzomboid:42.21")
assert(manifest.coordinateSpec.mapId=="unknown" and manifest.compatibility.verified==false)
local result=finish(Packs.refreshJob({manifest},{},{enabled=true,reason="manual",nowMs=1000,
    build="42.21",mapId="fixture-active",activeMaps={"FixtureMap"},readModFile=read,
    config={pz_base_42_21={enabled=true,policy="manual"}}}))
assert(result.ledger[1].status=="ready",tostring(result.ledger[1].reason))
local cached=assert(result.cache.pz_base_42_21)
assert(#cached.records==2452,"Actual normalized base entities must survive ingestion")
assert(#cached.relations==40592,"Native repeated item entries must survive ingestion")
local classes,roomIds,distributions=0,{},{}
for _,record in ipairs(cached.records) do
    assert(record.kind~="item" and record.point==nil)
    for _,claim in ipairs(record.claims) do
        assert(claim.evidence=="annotation" and claim.applicability=="unknown")
    end
    if record.kind=="location_class" then
        classes=classes+1
        local room=record.properties.roomType
        assert(room~="all" and roomIds[room]==nil)
        assert(record.properties.targetKind=="room" and record.properties.selector=="room_type")
        roomIds[room]=record.id
    else distributions[record.id]=true end
end
assert(classes==515 and roomIds.kitchen,"One class per declared native room type")
local hammer,forceConditions=0,0
for _,edge in ipairs(cached.relations) do
    assert(edge.kind=="possible_source" and edge.claim.evidence=="annotation")
    assert(edge.claim.applicability=="unknown")
    if edge.from=="item:Base.Hammer" then
        hammer=hammer+1
        assert(distributions[edge.to] and edge.conditions.weightIsProbability==false)
        assert(edge.conditions.nativeWeight>0 and edge.conditions.nativeEntryIndex>=1)
    end
    if edge.conditions.forceForTiles or edge.conditions.forceForZones or edge.conditions.forceForItems then
        forceConditions=forceConditions+1
        assert(edge.conditions.containerPresence=="unverified")
    end
end
assert(hammer>10 and forceConditions>10,"Actual Hammer sources and literal force conditions must remain visible")
local active=assert(result.partitions[1])
local crossReferences=0
for _,edge in ipairs(active.relations) do if edge.from=="item:Base.Hammer" then crossReferences=crossReferences+1 end end
assert(crossReferences==hammer,"Canonical native item references must survive active domain filtering")
print("PASS actual vanilla snapshot discovery, bounded ingestion, duplicate entries, unknown provenance, room classes and item cross-references")
