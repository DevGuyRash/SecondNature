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
local discovery=finish(Packs.discoverJob({"KnoxAtlas"},read,"42.22.2"))
local manifest
for _,value in ipairs(discovery.manifests) do if value.providerId=="pz_base_42_21" then manifest=value end end
assert(manifest,"The built-in vanilla provider must pass real manifest discovery")
assert(manifest.sourceClass=="game_snapshot")
assert(manifest.lineageId=="theindiestone:projectzomboid:42.22.2")
assert(#manifest.compatibility.builds==1 and manifest.compatibility.builds[1]=="42.22.2")
assert(manifest.datasetVersion=="42.22.2-55365a5285f93e12")
assert(manifest.coordinateSpec.mapId=="unknown" and manifest.compatibility.verified==false)
local result=finish(Packs.refreshJob({manifest},{},{enabled=true,reason="manual",nowMs=1000,
    build="42.22.2",mapId="fixture-active",activeMaps={"FixtureMap"},readModFile=read,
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
local hammer,forceConditions,ambulanceMain,ambulanceJunk=0,0,0,0
local ambulanceId="distribution:pz_base_42_21:procedural:AmbulanceDriverOutfit"
assert(distributions[ambulanceId],"The installed profession distribution must remain queryable")
local surgicalGloves,medicalBag,forceAesthetic=false,false,false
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
    if edge.to==ambulanceId then
        local conditions=edge.conditions
        if conditions.sourcePath=="ProceduralDistributions.list.AmbulanceDriverOutfit.items" then
            ambulanceMain=ambulanceMain+1
            assert(conditions.nativeRolls==3 and conditions.weightIsProbability==false)
            if edge.from=="item:Base.Gloves_Surgical" then
                surgicalGloves=conditions.nativeEntryIndex==13 and conditions.nativeWeight==10
            elseif edge.from=="item:Base.Bag_MedicalBag" then
                medicalBag=conditions.nativeEntryIndex==31 and conditions.nativeWeight==0.5
            end
        elseif conditions.sourcePath=="ProceduralDistributions.list.AmbulanceDriverOutfit.junk.items" then
            ambulanceJunk=ambulanceJunk+1
            assert(conditions.nativeRolls==1)
        end
    end
    if edge.from=="distribution:pz_base_42_21:procedural:StoreCounterCleaning"
        and edge.to=="location_class:pz_base_42_21:room:aesthetic" then
        local conditions=edge.conditions
        forceAesthetic=conditions.min==0 and conditions.max==99 and conditions.containerType=="counter"
            and conditions.forceForTiles=="location_shop_accessories_01_0;location_shop_accessories_01_1;location_shop_accessories_01_2;location_shop_accessories_01_3;location_shop_accessories_01_20;location_shop_accessories_01_21;location_shop_accessories_01_22;location_shop_accessories_01_23"
            and conditions.eligibility=="unverified"
    end
end
assert(hammer>10 and forceConditions>10,"Actual Hammer sources and literal force conditions must remain visible")
assert(ambulanceMain==18 and ambulanceJunk==5 and surgicalGloves and medicalBag,
    "Installed AmbulanceDriverOutfit items must preserve their literal weights, rolls, indices and separate junk array")
assert(forceAesthetic,"An installed tile condition must remain exact without claiming eligibility")
local active=assert(result.partitions[1])
local crossReferences=0
for _,edge in ipairs(active.relations) do if edge.from=="item:Base.Hammer" then crossReferences=crossReferences+1 end end
assert(crossReferences==hammer,"Canonical native item references must survive active domain filtering")
print("PASS actual vanilla snapshot discovery, bounded ingestion, duplicate entries, unknown provenance, room classes and item cross-references")
