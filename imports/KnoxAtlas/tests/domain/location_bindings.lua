if package and debug then
    local source=debug.getinfo(1,"S").source:sub(2)
    local root=source:match("^(.*)/tests/domain/location_bindings%.lua$") or "."
    package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end

local Catalog=require "KnoxAtlas/Catalog"
local Candidates=require "KnoxAtlas/LocationCandidates"
local Json=require "KnoxAtlas/Json"
local LocationBindings=require "KnoxAtlas/LocationBindings"
local Packs=require "KnoxAtlas/Packs"
local Query=require "KnoxAtlas/Query"
local passed=0

local function equal(actual,expected,message)
    assert(actual==expected,(message or "value")..". Expected "..tostring(expected)..", got "..tostring(actual))
end

local function finish(job,budget)
    for _=1,1000000 do
        local result=job.step(budget or 19)
        assert(not result.error,result.error)
        if result.done then return assert(result.result) end
    end
    error("Location binding check exceeded its work bound")
end

local function expandedRelations(partition)
    local values={}
    local nextRelation=Catalog.sourceRelations(partition)
    while true do local relation=nextRelation();if not relation then return values end;values[#values+1]=relation end
end

local function test(name,body)
    body(); passed=passed+1; print("PASS "..name)
end

local function point(map,x)
    return {x=x or 10,y=20,z=1,mapId=map or "fixture-map"}
end

local function room(id,roomType,map,evidence,sourceId)
    return {id=id,kind="room",name="Mapped "..roomType,properties={category=roomType},
        claims={{id=id:sub(1,210)..":placement",sourceId=sourceId or "local_game",lineageId=map or "fixture-map",
            evidence=evidence or "placement",applicability="matched",point=point(map)}}}
end

local function item(id,name)
    return {id=id,kind="item",name=name,claims={{id=id..":definition",sourceId="local_game",lineageId="native-definitions",
        evidence="definition",applicability="matched",certainty="defined"}}}
end

local function native(records,version)
    return {sourceId="local_game",signature=version or "native-v1",manifest={sourceClass="local",lineageId="native-definitions"},
        records=records or {item("item:Base.Hammer","Hand hammer"),item("item:Base.Nails","Global nails"),
            room("room:kitchen","kitchen"),room("room:bathroom","bathroom"),room("room:other-map","kitchen","other-map"),
            room("room:definition","kitchen",nil,"definition"),room("room:observed","kitchen",nil,"observation"),
            room("room:forged","kitchen",nil,"placement","external")},relations={}}
end

local function class(id,roomType,claims)
    return {id=id,kind="location_class",domain="locations",name=roomType.." source",properties={selector="room_type",targetKind="room",roomType=roomType},
        claims=claims or {{id=id..":source",applicability="unknown",evidence="annotation",conditions={serverOverride="unknown"}}}}
end

local function edge(id,from,to,conditions)
    return {id=id,from=from,to=to,kind="possible_source",domain="locations",claim={evidence="possible_source",conditions=conditions or {}}}
end

local function provider(id,roomType)
    local classId="location_class:"..id..":room"
    local distributionId="distribution:"..id..":tools"
    return {sourceId=id,signature=id.."-v1",manifest={lineageId="lineage:"..id,sourceClass="external_snapshot",selectedDomains={"distributions","locations"}},
        records={class(classId,roomType or "kitchen"),{id=distributionId,kind="distribution",name="Tools",claims={{evidence="annotation"}}}},
        relations={edge("item-source:"..id,"item:Base.Hammer",distributionId,{nativeWeight=4,weightIsProbability=false}),
            edge("room-source:"..id,distributionId,classId,{containerType="counter",min=0,max=2,containerPresence="unverified"})}}
end

local function catalog(partitions,localPartition)
    local all={localPartition}
    for _,partition in ipairs(partitions) do all[#all+1]=partition end
    return finish(Catalog.buildJob(all))
end

local function search(snapshot,text)
    return finish(Query.searchJob(snapshot,assert(Query.parse(text))))
end

test("installed source facts resolve the hand hammer only to verified kitchen rooms",function()
    local m={schema=1,providerId="base-facts",lineageId="base-game",datasetVersion="fixture-v1",manifestChecksum="fixture-manifest",
        attribution="Synthetic game source fixture",license="Synthetic fixture permission",accessStatus="approved",cache={retentionAllowed=true},
        coordinateSpec={frame="pz-world-tiles"},compatibility={builds={"42.fixture"},maps={"FixtureMap"}},
        domains={"distributions","locations","labels"},modId="fixture-mod",segments={"media/knoxatlas/base-facts.json"}}
    local p=provider("base-facts")
    p.records[#p.records+1]=class("location_class:base-facts:all","all")
    p.records[#p.records+1]={id="distribution:base-facts:global",kind="distribution",name="Global distribution",domain="distributions"}
    p.relations[#p.relations+1]=edge("global-item","item:Base.Nails","distribution:base-facts:global")
    p.relations[#p.relations+1]=edge("global-class","distribution:base-facts:global","location_class:base-facts:all")
    p.records[2].domain="distributions"
    local bytes=assert(Json.encode({records=p.records,relations=p.relations}))
    local loaded=finish(Packs.refreshJob({m},{},{enabled=true,config={["base-facts"]={enabled=true,policy="manual",domains={"distributions","locations"}}},
        reason="manual",nowMs=1000,build="42.fixture",mapId="fixture-map",activeMaps={"FixtureMap"},readModFile=function() return bytes end}))
    equal(#loaded.partitions,1); equal(#loaded.partitions[1].records,4)
    equal(loaded.partitions[1].records[1].properties.selector,"room_type")
    equal(#loaded.partitions[1].relations,4,"Cross-source native item references must survive activation")
    local localPartition=native()
    local bound=finish(LocationBindings.job(loaded.partitions,localPartition,"fixture-map"),1)
    equal(bound.coverage.classes,2); equal(bound.coverage.globalClasses,1); equal(bound.coverage.rooms,2)
    equal(bound.coverage.matchedClasses,1); equal(bound.coverage.unmatchedClasses,0)
    local snapshot=catalog(bound.partitions,localPartition)
    local result=search(snapshot,'id = "item:Base.Hammer"')
    equal(result.total,1); equal(result.rows[1].name,"Hand hammer")
    equal(Candidates.count(result.rows[1].locationCandidates),1)
    local candidate=Candidates.at(result.rows[1].locationCandidates,1)
    equal(candidate.locationId,"room:kitchen"); equal(candidate.possible,true); equal(candidate.point.z,1)
    equal(candidate.placementEvidence[1].evidence,"placement"); equal(candidate.placementEvidence[1].sourceId,"local_game")
    local binding,weight,container
    for _,claim in ipairs(candidate.evidence) do
        equal(claim.sourceId,"base-facts"); equal(claim.lineageId,"base-game")
        if claim.certainty=="class_match_not_container_presence" then
            equal(claim.evidence,"possible_source")
            if claim.conditions.serverOverride then binding=claim end
        end
        weight=weight or claim.conditions.nativeWeight
        container=container or claim.conditions.containerType
    end
    assert(binding); equal(binding.applicability,"unknown"); equal(binding.conditions.serverOverride,"unknown")
    equal(binding.conditions.containerPresence,"unverified"); equal(weight,4); equal(container,"counter")
    equal(Catalog.resolve(snapshot,"item:Base.Hammer").claims[1].evidence,"definition")
    local global=search(snapshot,'id = "item:Base.Nails"').rows[1]
    equal(Candidates.count(global.locationCandidates),0); equal(global.locationCount,0)
    equal(#loaded.partitions[1].relations,4,"Binding cannot mutate source facts")
end)

test("each provider owns its derived evidence after real catalog normalization",function()
    local first,second=provider("one"),provider("two")
    second.manifest.lineageId=first.manifest.lineageId
    first.records[1].claims[1].applicability="matched"
    local localPartition=native()
    local bound=finish(LocationBindings.job({first,second},localPartition,"fixture-map"))
    equal(#bound.partitions,2); equal(bound.partitions[1].sourceId,"one"); equal(bound.partitions[2].sourceId,"two")
    local result=search(catalog(bound.partitions,localPartition),'id = "item:Base.Hammer"')
    equal(Candidates.count(result.rows[1].locationCandidates),1)
    local sources={}
    for _,claim in ipairs(Candidates.at(result.rows[1].locationCandidates,1).evidence) do
        if claim.certainty=="class_match_not_container_presence" then sources[claim.sourceId]=claim end
    end
    equal(sources.one.applicability,"matched"); equal(sources.two.applicability,"unknown")
    equal(sources.one.lineageId,"lineage:one"); equal(sources.two.lineageId,"lineage:one")
    equal(#first.relations,2); equal(#second.relations,2)
end)

test("exact selectors reject fuzzy names and bind room IDs only once per class",function()
    local p=provider("exact","Kitchen")
    p.records[#p.records+1]=class("location_class:exact:unknown","warehouse")
    p.records[#p.records+1]=class("location_class:exact:unsupported","kitchen")
    p.records[4].properties.selector="display_name"
    p.records[#p.records+1]=class("location_class:exact:incompatible","kitchen",{{evidence="annotation",applicability="incompatible"}})
    p.records[#p.records+1]=p.records[1]
    local localPartition=native({room("room:kitchen","kitchen"),room("room:case","Kitchen"),room("room:case","Kitchen")})
    local bound=finish(LocationBindings.job({p},localPartition,"fixture-map"))
    equal(bound.coverage.classes,4); equal(bound.coverage.rooms,2); equal(bound.coverage.unsupportedClasses,1)
    equal(bound.coverage.unmatchedClasses,1); equal(bound.coverage.relations,1)
    equal(expandedRelations(bound.partitions[1])[3].to,"room:case")
end)

test("domain changes and map changes invalidate bindings without inventing placement",function()
    local p=provider("domains")
    local localPartition=native()
    local enabled=LocationBindings.job({p},localPartition,"fixture-map")
    local same=LocationBindings.job({p},localPartition,"fixture-map")
    equal(enabled.signature,same.signature)
    local first=finish(enabled)
    local repeated=finish(same)
    equal(expandedRelations(first.partitions[1])[3].id,expandedRelations(repeated.partitions[1])[3].id)
    equal(first.partitions[1].signature,repeated.partitions[1].signature)
    p.manifest.selectedDomains={"labels"}
    local disabled=LocationBindings.job({p},localPartition,"fixture-map")
    assert(enabled.signature~=disabled.signature); equal(finish(disabled).coverage.relations,0)
    p.manifest.selectedDomains={"locations"}
    local changed=LocationBindings.job({p},localPartition,"other-map")
    assert(changed.signature~=enabled.signature)
    local mapped=finish(changed); equal(mapped.coverage.relations,1); equal(expandedRelations(mapped.partitions[1])[3].to,"room:other-map")
    local unavailable=finish(LocationBindings.job({p},nil,"fixture-map"))
    equal(unavailable.coverage.relations,0); equal(unavailable.coverage.nativeUnavailable,true)
    localPartition.signature="native-v2"
    assert(LocationBindings.job({p},localPartition,"fixture-map").signature~=enabled.signature)
    p.signature="domains-v2"
    assert(LocationBindings.job({p},native(),"fixture-map").signature~=enabled.signature)
end)

test("bounded bindings keep partial coverage and cancel without changing inputs",function()
    local p=provider("bounded")
    local records={item("item:Base.Hammer","Hand hammer")}
    for index=1,50 do records[#records+1]=room("room:kitchen-"..index,"kitchen") end
    local localPartition=native(records)
    local bound=finish(LocationBindings.job({p},localPartition,"fixture-map",{maxRelations=1}),1)
    equal(bound.coverage.relations,1); equal(bound.coverage.partial,true); equal(bound.partitions[1].coverage.partial,true)
    equal(bound.partitions[1].coverage.locationBindings.relationLimit,true)
    local result=search(catalog(bound.partitions,localPartition),'id = "item:Base.Hammer"')
    equal(result.total,1); equal(result.partial,true); equal(Candidates.count(result.rows[1].locationCandidates),1)
    local job=LocationBindings.job({p},localPartition,"fixture-map")
    equal(job.step(1).done,false); job.cancel()
    local cancelled=job.step(1); equal(cancelled.done,true); equal(cancelled.error,"Cancelled")
    equal(#p.relations,2); equal(#p.records,2)
end)

test("long canonical IDs and colliding input relation IDs produce bounded unique binding IDs",function()
    local p=provider("long")
    p.sourceId=string.rep("s",128); p.manifest.lineageId=string.rep("l",256)
    p.records[1].id="location_class:"..string.rep("c",241)
    p.relations[2].to=p.records[1].id
    local localPartition=native({room("room:"..string.rep("r",251),"kitchen")})
    local first=finish(LocationBindings.job({p},localPartition,"fixture-map"))
    local collided=expandedRelations(first.partitions[1])[3].id
    p.relations[#p.relations+1]=edge(collided,"item:Base.Hammer","distribution:long:tools")
    local second=finish(LocationBindings.job({p},localPartition,"fixture-map"))
    local derived=expandedRelations(second.partitions[1])[4]
    assert(#derived.id<=240); assert(#derived.claim.id<=256); assert(derived.id~=collided)
    equal(derived.from,p.records[1].id); equal(derived.to,localPartition.records[1].id)
    local snapshot=catalog(second.partitions,localPartition)
    equal(snapshot.coverage.unresolvedRelations,2)
end)

test("regional class bindings cannot attach to other or unknown native room regions",function()
    local p=provider("regional");p.manifest.selectedRegions={"north"}
    p.records[1].properties.regionId="north"
    local a,b,c=room("room:north","kitchen"),room("room:south","kitchen"),room("room:unknown","kitchen")
    a.properties.regionId="north";b.properties.regionId="south"
    local localPartition=native({a,b,c})
    local first=finish(LocationBindings.job({p},localPartition,"fixture-map"))
    equal(first.coverage.relations,1);equal(expandedRelations(first.partitions[1])[3].to,"room:north")
    p.manifest.selectedRegions={"south"}
    local second=finish(LocationBindings.job({p},localPartition,"fixture-map"))
    assert(first.signature~=second.signature,"Region policy changes must invalidate prior derived bindings")
    equal(second.coverage.relations,1);equal(expandedRelations(second.partitions[1])[3].to,"room:south")
    p.manifest.selectedRegions={}
    equal(finish(LocationBindings.job({p},localPartition,"fixture-map")).coverage.relations,0)
end)

print("Location binding contracts. "..passed.." passed")
