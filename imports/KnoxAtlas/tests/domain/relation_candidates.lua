if package and debug then
    local source=debug.getinfo(1,"S").source:sub(2)
    local root=source:match("^(.*)/tests/domain/relation_candidates%.lua$") or "."
    package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end

local Catalog=require "KnoxAtlas/Catalog"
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
    equal(#row.locations,2); equal(#row.locationCandidates,2)
    equal(row.point,nil); equal(row.requiresLocationChoice,true); equal(row.locationsComplete,true)
    local byId={}
    for _,candidate in ipairs(row.locationCandidates) do byId[candidate.locationId]=candidate end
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
    for _,claim in ipairs(row.evidence) do assert(claim.evidence~="observation","Room observations cannot become item observations") end
    equal(graph.entitiesById["item:Hammer"].claims[1].evidence,"definition")
    equal(search(graph,'id = "item:Hammer" AND evidence = observation').total,0)
    equal(result.selectionComplete,true); equal(result.countExact,true)
end)

check("recipes and unmapped classes remain searchable without invented coordinates",function()
    for _,text in ipairs({"unmapped tool","crafted tool"}) do
        local row=search(graph,text).rows[1]
        equal(#row.locations,0); equal(#row.locationCandidates,0)
        equal(row.point,nil); equal(row.requiresLocationChoice,false)
    end
end)

check("candidate visibility follows the same predicate as mapped results",function()
    local result=search(graph,"hammer",{includeEntity=function(value) return value.id~="room:Library" end})
    local row=result.rows[1]
    equal(#row.locations,1); equal(row.locationCandidates[1].locationId,"room:Annex")
    equal(row.point.x,30); equal(row.requiresLocationChoice,true)
    equal(row.locationsComplete,true)
end)

check("location caps preserve full item selection and unknown spatial membership",function()
    local result=search(graph,"hammer",{maxLocations=1})
    equal(result.total,1); equal(result.entityIds[1],"item:Hammer")
    equal(result.countExact,true); equal(result.selectionComplete,true); equal(result.partial,true)
    equal(result.locationsComplete,false); equal(result.rows[1].locationsComplete,false)
    equal(result.rows[1].point,nil); equal(result.rows[1].requiresLocationChoice,true)
    equal(#result.rows[1].locations,1)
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
    equal(result.partial,true); equal(result.locationsComplete,false)
    equal(#result.rows[1].locations,1); equal(result.rows[1].locationsComplete,true)
    equal(#result.rows[2].locations,0); equal(result.rows[2].locationsComplete,false)
    assert(#result.reasons>0)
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
    equal(#row.locations,1); equal(row.locationCandidates[1].locationId,"building:Mapped")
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

print("Relation candidate checks "..passed.." passed")
return "PASS relation candidate behavior"
