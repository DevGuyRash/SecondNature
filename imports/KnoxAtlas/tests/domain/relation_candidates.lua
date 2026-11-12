if package and debug then
    local source=debug.getinfo(1,"S").source:sub(2)
    local root=source:match("^(.*)/tests/domain/relation_candidates%.lua$") or "."
    package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end

local Catalog=require "KnoxAtlas/Catalog"
local Candidates=require "KnoxAtlas/LocationCandidates"
local Query=require "KnoxAtlas/Query"
local passed=0

local function equal(actual,expected)
    assert(actual==expected,"Expected "..tostring(expected)..", got "..tostring(actual))
end

local function finish(job,budget)
    for _=1,200000 do
        local update=job.step(budget or 53)
        assert(not update.error,update.error)
        if update.done then return assert(update.result) end
    end
    error("Relation candidate check exceeded its work bound")
end

local function point(x,y,z)
    return {x=x,y=y,z=z or 0,mapId="fixture-map"}
end

local function entity(id,kind,name,coordinates,evidence)
    return {id=id,kind=kind,name=name or id,claims={{id=id..":claim",evidence=evidence or "definition",
        applicability="matched",point=coordinates}}}
end

local function edge(id,from,to,kind,conditions,applicability)
    return {id=id,from=from,to=to,kind=kind or "possible_source",conditions=conditions,
        claim={id=id..":claim",evidence=kind=="produced_by" and "definition" or "possible_source",
            applicability=applicability or "unknown",conditions=conditions,certainty="candidate_requires_conditions"}}
end

local function snapshot(records,relations)
    return finish(Catalog.buildJob({{sourceId="relation-fixture",signature="independent-graph",
        manifest={lineageId="relation-fixture",evidence="definition",applicability="matched"},
        records=records,relations=relations}}))
end

local function search(catalog,text,limits,scope)
    return finish(Query.searchJob(catalog,assert(Query.parse(text)),scope,limits))
end

local function check(name,fn)
    fn(); passed=passed+1; print("PASS "..name)
end

local graph=snapshot({
    entity("item:Hammer","item","Hammer"),
    entity("item:Unmapped","item","Unmapped tool"),
    entity("item:Crafted","item","Crafted tool"),
    entity("distribution:Tools","distribution"),
    entity("distribution:Unmapped","distribution"),
    entity("location_class:Shelves","location_class"),
    entity("location_class:Counter","location_class"),
    entity("location_class:Unmapped","location_class"),
    entity("recipe:Tool","recipe"),
    entity("room:Library","room",nil,point(10,20,1),"observation"),
    entity("building:Library","building",nil,point(100,200)),
    entity("room:Annex","room",nil,point(30,40,2),"placement")
},{
    edge("loot:hammer","item:Hammer","distribution:Tools",nil,{nativeWeight=12,weightIsProbability=false}),
    edge("source:shelves","distribution:Tools","location_class:Shelves",nil,{forceForZones="TownZone",eligibility="unverified"}),
    edge("source:counter","distribution:Tools","location_class:Counter",nil,{max=99,eligibility="unverified"}),
    edge("place:shelves","location_class:Shelves","room:Library",nil,{containerType="shelves",containerPresence="unverified"}),
    edge("place:counter","location_class:Counter","room:Library",nil,{containerType="counter",containerPresence="unverified"}),
    edge("place:annex","location_class:Shelves","room:Annex",nil,{containerType="shelves",containerPresence="unverified"}),
    edge("within:library","room:Library","building:Library","within"),
    edge("loot:unmapped","item:Unmapped","distribution:Unmapped"),
    edge("source:unmapped","distribution:Unmapped","location_class:Unmapped"),
    edge("recipe:output","item:Crafted","recipe:Tool","produced_by"),
    edge("recipe:irrelevant","recipe:Tool","room:Library"),
    edge("cycle","location_class:Counter","distribution:Tools")
})

check("plain item search resolves mapped candidates and retains every conditional path",function()
    local result=search(graph,"hammer")
    equal(result.total,1); equal(result.entityIds[1],"item:Hammer")
    local row=result.rows[1]
    equal(row.locationCount,2); equal(Candidates.count(row.locationCandidates),2)
    equal(row.point,nil); equal(row.requiresLocationChoice,true); equal(row.locationsComplete,true)
    local byId={}
    for _,candidate in Candidates.iter(row.locationCandidates) do byId[candidate.locationId]=candidate end
    local library=assert(byId["room:Library"])
    equal(library.point.x,10); equal(library.point.y,20); equal(library.point.z,1)
    equal(library.possible,true); equal(#library.evidence,5); equal(#library.relationIds,5)
    local paths={}
    for _,claim in ipairs(library.evidence) do
        equal(claim.evidence,"possible_source"); equal(claim.applicability,"unknown")
        paths[claim.id]=claim
    end
    equal(paths["loot:hammer:claim"].conditions.nativeWeight,12)
    equal(paths["loot:hammer:claim"].conditions.weightIsProbability,false)
    equal(paths["source:shelves:claim"].conditions.forceForZones,"TownZone")
    equal(paths["place:counter:claim"].conditions.containerPresence,"unverified")
    equal(library.placementEvidence[1].evidence,"observation")
    for _,claim in ipairs(Candidates.evidence(row.evidence)) do assert(claim.evidence~="observation","Room observations cannot become item observations") end
    equal(Catalog.resolve(graph,"item:Hammer").claims[1].evidence,"definition")
    equal(search(graph,'id = "item:Hammer" AND evidence = observation').total,0)
    equal(result.selectionComplete,true); equal(result.countExact,true)
end)

check("recipes and unmapped classes remain searchable without invented coordinates",function()
    for _,text in ipairs({"unmapped tool","crafted tool"}) do
        local row=search(graph,text).rows[1]
        equal(row.locationCount,0); equal(Candidates.count(row.locationCandidates),0)
        equal(row.point,nil); equal(row.requiresLocationChoice,false)
    end
end)

check("candidate visibility follows the same predicate as mapped results",function()
    local result=search(graph,"hammer",{includeEntity=function(value) return value.id~="room:Library" end})
    local row=result.rows[1]
    equal(row.locationCount,1); equal(Candidates.at(row.locationCandidates,1).locationId,"room:Annex")
    equal(row.point.x,30); equal(row.requiresLocationChoice,true)
    equal(row.locationsComplete,true)
end)

check("location caps preserve full item selection and unknown spatial membership",function()
    local result=search(graph,"hammer",{maxLocations=1})
    equal(result.total,1); equal(result.entityIds[1],"item:Hammer")
    equal(result.countExact,true); equal(result.selectionComplete,true); equal(result.partial,true)
    equal(result.locationsComplete,false); equal(result.rows[1].locationsComplete,false)
    equal(result.rows[1].point,nil); equal(result.rows[1].requiresLocationChoice,true)
    equal(result.rows[1].locationCount,1)
    local scoped=search(graph,"hammer",{maxLocations=1},{area={center=point(30,40,2),radius=0}})
    equal(scoped.total,0); equal(scoped.unknown,1); equal(scoped.partial,true)
    local floor=search(graph,'id = "item:Hammer" AND floor = 2',{maxLocations=1})
    equal(floor.total,0); equal(floor.unknown,1)
end)

check("visit depth and relation caps disclose incomplete candidate traversal",function()
    for _,limit in ipairs({{maxJoinVisits=2},{maxJoinDepth=2},{maxRelations=1}}) do
        local result=search(graph,"hammer",limit)
        equal(result.total,1); equal(result.rows[1].locationsComplete,false)
        equal(result.partial,true); equal(result.selectionComplete,true)
        assert(#result.reasons>0)
    end
end)

check("a shared location work budget preserves exact IDs across matching items",function()
    local catalog=snapshot({entity("item:A","item","Hammer A"),entity("item:B","item","Hammer B"),
        entity("distribution:Shared","distribution"),entity("room:Shared","room",nil,point(15,25),"placement")},{
        edge("source:a","item:A","distribution:Shared"),edge("source:b","item:B","distribution:Shared"),
        edge("source:room","distribution:Shared","room:Shared")})
    local result=search(catalog,"hammer",{maxLocationVisits=2})
    equal(result.total,2); equal(#result.entityIds,2)
    equal(result.entityIds[1],"item:A"); equal(result.entityIds[2],"item:B")
    equal(result.countExact,true); equal(result.selectionComplete,true)
    equal(result.partial,false); equal(result.locationsComplete,true)
    equal(result.rows[1].locationCount,1); equal(result.rows[1].locationsComplete,true)
    equal(result.rows[2].locationCount,1); equal(result.rows[2].locationsComplete,true)
    equal(Candidates.at(result.rows[2].locationCandidates,1).locationId,"room:Shared")
    equal(#result.reasons,0)
    local disjoint=snapshot({entity("item:A","item","Hammer A"),entity("item:B","item","Hammer B"),
        entity("distribution:A","distribution"),entity("distribution:B","distribution"),
        entity("room:A","room",nil,point(15,25),"placement"),entity("room:B","room",nil,point(35,45),"placement")},{
        edge("source:a","item:A","distribution:A"),edge("source:b","item:B","distribution:B"),
        edge("source:room:a","distribution:A","room:A"),edge("source:room:b","distribution:B","room:B")})
    local bounded=search(disjoint,"hammer",{maxLocationVisits=2})
    equal(bounded.total,2);equal(bounded.partial,true);equal(bounded.locationsComplete,false)
    equal(bounded.rows[1].locationCount,1);equal(bounded.rows[2].locationCount,0)
    equal(bounded.rows[2].locationsComplete,false)
end)

check("unmapped rooms may reach a building while incompatible edges are excluded",function()
    local catalog=snapshot({entity("item:Tool","item","Tool"),entity("distribution:Tool","distribution"),
        entity("room:NoPoint","room"),entity("building:Mapped","building",nil,point(70,80),"placement"),
        entity("room:Incompatible","room",nil,point(1,2),"placement")},{
        edge("tool:distribution","item:Tool","distribution:Tool"),
        edge("distribution:room","distribution:Tool","room:NoPoint"),
        edge("room:building","room:NoPoint","building:Mapped","within"),
        edge("incompatible","distribution:Tool","room:Incompatible",nil,nil,"incompatible")})
    local row=search(catalog,"kind = item").rows[1]
    equal(row.locationCount,1); equal(Candidates.at(row.locationCandidates,1).locationId,"building:Mapped")
    equal(row.point.x,70); equal(row.point.y,80); equal(row.requiresLocationChoice,true)
end)

check("lazy candidate work remains sliced and cancellable",function()
    local job=Query.searchJob(graph,assert(Query.parse("hammer")))
    equal(job.step(1).done,false)
    job.cancel()
    local update=job.step(1)
    equal(update.done,true); equal(update.result.canceled,true)
    equal(update.result.countExact,false); equal(update.result.selectionComplete,false)
end)

check("compact candidate proofs retain their bounded independent source claims",function()
    local records={entity("item:Many","item","Many"),entity("room:Many","room",nil,point(10,20),"placement")}
    local relations={}
    for index=1,300 do
        local id="distribution:Many:"..index
        records[#records+1]=entity(id,"distribution")
        relations[#relations+1]=edge("item-branch:"..index,"item:Many",id)
        relations[#relations+1]=edge("room-branch:"..index,id,"room:Many")
    end
    local row=search(snapshot(records,relations),"id = item:Many").rows[1]
    equal(Candidates.count(row.locationCandidates),1);equal(row.locationsComplete,false);equal(row.point,nil)
    local candidate=Candidates.at(row.locationCandidates,1)
    equal(#candidate.evidence,256);equal(#candidate.relationIds,256)
    equal(candidate.relationIds[1],"item-branch:1");equal(candidate.relationIds[2],"room-branch:1")
    equal(candidate.relationIds[255],"item-branch:128");equal(candidate.relationIds[256],"room-branch:128")
    equal(candidate.locationId,"room:Many");equal(candidate.point.x,10);equal(candidate.point.y,20)
end)

check("repeated relation identities preserve distinct conditional claims",function()
    local catalog=snapshot({entity("item:Tool","item","Tool"),entity("room:R","room",nil,point(10,20),"placement")},{
        {id="shared-edge",from="item:Tool",to="room:R",kind="possible_source",claim={id="claim:a",evidence="possible_source",applicability="unknown",conditions={branch=1}}},
        {id="shared-edge",from="item:Tool",to="room:R",kind="possible_source",claim={id="claim:b",evidence="possible_source",applicability="unknown",conditions={branch=2}}}})
    local row=search(catalog,'id = "item:Tool"').rows[1]
    equal(Candidates.count(row.locationCandidates),1);equal(row.locationsComplete,true)
    local candidate=Candidates.at(row.locationCandidates,1)
    equal(#candidate.evidence,2);equal(#candidate.relationIds,1)
    local branches={}
    for _,claim in ipairs(candidate.evidence) do branches[claim.id]=claim.conditions.branch end
    equal(branches["claim:a"],1);equal(branches["claim:b"],2)
end)

check("combined sources retain the effective room outside a native view",function()
    local Native=require "KnoxAtlas/NativeLocations"
    local geometry=Native.builder("fixture","fixture",nil,2)
    geometry.beginBuilding("building:fixture:1",0,0,20,20)
    geometry.addRoom("room:fixture:2","kitchen",20,20,0,1)
    geometry.endBuilding({"kitchen"})
    local native=Catalog.recordSource(geometry.finish("native-geometry"))
    local custom=Catalog.recordBuilder("fixture","fixture")
    custom.add({id="room:fixture:2",kind="room",name="Effective modified room",point={x=999,y=888,z=2,mapId="fixture"},
        properties={approachRequired=true,approachReason="Custom approach"},
        claims={{id="custom-placement",sourceId="fixture",lineageId="fixture",evidence="placement",applicability="matched",point={x=999,y=888,z=2,mapId="fixture"}}}})
    local buildingOnly=Catalog.recordSource({kind="native-building-view",count=1,signature="building-view",storage=native.storage,
        normalized=true,nativeLocations=native.nativeLocations,
        idAt=function(index) if index==1 then return "building:fixture:1" end end,
        indexOf=function(id) if id=="building:fixture:1" then return 1 end end,
        resolve=function(id,owner,pulse) if id=="building:fixture:1" then return native.resolve(id,owner,pulse) end end,
        resolveAt=function(index,owner,id) if index==1 then return native.resolveAt(1,owner,id) end end,
        pointAt=function(index) if index==1 then return native.pointAt(1) end end})
    local combined=Catalog.combineRecordSources({custom.finish("custom"),buildingOnly},"combined")
    local catalog=finish(Catalog.buildJob({{sourceId="fixture",signature="fixture",manifest={sourceClass="local",lineageId="fixture"},recordSource=combined,
        records={{id="item:Tool",kind="item",name="Tool"}},relations={{id="link",from="item:Tool",to="room:fixture:2",kind="possible_source"}}}}))
    equal(Catalog.count(catalog),3)
    local candidate=Candidates.at(search(catalog,'id = "item:Tool"').rows[1].locationCandidates,1)
    equal(candidate.point.x,999);equal(candidate.point.y,888);equal(candidate.point.z,2)
    equal(candidate.placementEvidence[1].id,"custom-placement");equal(candidate.approachReason,"Custom approach")
end)

check("native views retain their independent placement owners",function()
    local Native=require "KnoxAtlas/NativeLocations"
    local geometry=Native.builder("fixture","fixture",nil,3)
    geometry.beginBuilding("building:fixture:1",0,0,40,20)
    geometry.addRoom("room:fixture:2","kitchen",20,20,0,1)
    geometry.addRoom("room:fixture:3","kitchen",60,20,0,1)
    geometry.endBuilding({"kitchen"})
    local native=geometry.finish("shared-native-geometry")
    local function view(id,ordinal)
        return Catalog.recordSource({kind="native-locations",count=1,signature=id,storage=native.storage,normalized=true,nativeLocations=native.nativeLocations,
            idAt=function(index) if index==1 then return id end end,
            indexOf=function(value) if value==id then return 1 end end,
            resolve=function(value,owner,pulse) if value==id then return native.resolve(value,owner,pulse) end end,
            resolveAt=function(index,owner,value) if index==1 then return native.resolveAt(ordinal,owner,value) end end,
            pointAt=function(index) if index==1 then return native.pointAt(ordinal) end end})
    end
    local catalog=finish(Catalog.buildJob({
        {sourceId="fixture",signature="fixture",manifest={sourceClass="local",lineageId="fixture"},
            records={{id="item:Tool",kind="item",name="Tool"},{id="building:fixture:1",kind="building",name="Building",point={x=20,y=10,z=0,mapId="fixture"}}},
            relations={{id="to-a",from="item:Tool",to="room:fixture:2",kind="possible_source"},{id="to-b",from="item:Tool",to="room:fixture:3",kind="possible_source"}}},
        {sourceId="source_a",signature="a",manifest={sourceClass="local",lineageId="lineage-a"},recordSource=view("room:fixture:2",2)},
        {sourceId="source_b",signature="b",manifest={sourceClass="local",lineageId="lineage-b"},recordSource=view("room:fixture:3",3)}}))
    local owners,coordinates={},{ }
    for _,candidate in Candidates.iter(search(catalog,'id = "item:Tool"').rows[1].locationCandidates) do
        owners[candidate.locationId]=candidate.placementEvidence[1].sourceId
        coordinates[candidate.locationId]=candidate.point.x
    end
    equal(owners["room:fixture:2"],"source_a");equal(owners["room:fixture:3"],"source_b")
    equal(coordinates["room:fixture:2"],10);equal(coordinates["room:fixture:3"],30)
end)

print("Relation candidate checks "..passed.." passed")
return "PASS relation candidate behavior"
