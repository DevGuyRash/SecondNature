local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Packs=require "KnoxAtlas/Packs"
local Catalog=require "KnoxAtlas/Catalog"
local Query=require "KnoxAtlas/Query"
local Json=require "KnoxAtlas/Json"

local function finish(job)
    for _=1,2000000 do
        local state=job.step(10000)
        if state.done then assert(not state.error,state.error); return state.result end
    end
    error("Community reference job exceeded its verification bound")
end
local reads=0
local function read(_,path,maximum)
    reads=reads+1
    local name=assert(path:match("^media/knoxatlas/([A-Za-z0-9_.-]+)$"))
    local bytes
    if type(readFixture)=="function" then bytes=readFixture(name)
    else
        local file=assert(io.open(root.."/Contents/mods/KnoxAtlas/42/"..path,"rb"))
        bytes=file:read("*a"); file:close()
    end
    assert(#bytes<=maximum,"Installed reference file exceeds its caller's limit")
    return bytes
end
local discovery=finish(Packs.discoverJob({"KnoxAtlas"},read,"42.22.2"))
local community,external={},{ }
for _,manifest in ipairs(discovery.manifests) do
    if manifest.providerId=="pkszth" then community[1]=manifest end
    if manifest.providerId=="pkszth" or manifest.providerId=="knoxtoolkit" or manifest.providerId=="pzwiki" then external[#external+1]=manifest end
end
assert(#community==1 and #external==3,"Actual installed registry must discover three external publishers")
assert(community[1].containsCoordinates and not community[1].compatibility.verified)
assert(community[1].coordinateSpec.mapId=="publisher_reference_unvalidated")
local function refresh(manifests,previous,enabled,reader,extra)
    local policy={enabled=enabled,readModFile=reader or read,reason="manual",nowMs=1000,
        build="42.22.2",mapId="actual-test-map",activeMaps={"Muldraugh, KY"}}
    for key,value in pairs(extra or {}) do policy[key]=value end
    return finish(Packs.refreshJob(manifests,previous,policy))
end
local before=reads
local default=refresh(community,nil,nil)
assert(#default.partitions==0 and reads==before,"Installing the optional pack must not enable or read its data")
local loaded=refresh(community,nil,{pkszth=true})
assert(loaded.ledger[1].status=="ready",loaded.ledger[1].reason)
local partition=assert(loaded.cache.pkszth)
assert(#partition.records==794 and #loaded.partitions==1)
assert(#loaded.roads==0 and #partition.relations==0,"Historical hints must not create routes or gameplay relations")
local rows,unknown,ids=0,0,{}
for _,record in ipairs(partition.records) do
    assert(record.kind=="reference" and record.point==nil and record.approach==nil)
    assert(record.properties.applicability=="unknown" and record.properties.currentWorldState=="unknown")
    for _,claim in ipairs(record.claims) do
        assert(claim.evidence=="annotation" and claim.applicability=="unknown" and claim.point==nil)
        assert(claim.sourceId=="pkszth" and claim.lineageId=="tanpopo:pkszth:hand-authored")
    end
    for _,row in ipairs(record.properties.publishedRows) do
        assert(row.category~="error" and row.hint~="get coordinate failed")
        rows=rows+1
    end
    local coordinate=record.properties.publishedCoordinate
    if coordinate.floorStatus=="unknown" then assert(coordinate.z==Json.null); unknown=unknown+1 end
    ids[record.id]=record
end
assert(rows==810 and unknown==9,"Source row coverage and unknown floors must survive native normalization")
local first=assert(ids["reference:pkszth.13946.2245.z0"])
assert(first.properties.publishedCoordinate.x==13946 and first.properties.publishedCoordinate.y==2245)
assert(first.properties.publishedRows[1].hint=="Kept in the stockroom" and first.properties.sourceLines[1]==12)
assert(ids["reference:pkszth.12073.6796.z1"] and ids["reference:pkszth.12073.6796.z0"],"Published distinct floors must remain separate references")
assert(ids["reference:pkszth.10618.10561.zunknown"].properties.publishedCoordinate.z==Json.null)
local catalog=finish(Catalog.buildJob(loaded.partitions))
local function search(current,expression)
    return finish(Query.searchJob(current,assert(Query.parse(expression))))
end
local found=search(catalog,"Kept stockroom")
local seen=false
for _,id in ipairs(found.entityIds) do if id==first.id then seen=true end end
assert(seen,"The published hint must be searchable through the production query engine")
for _,row in ipairs(found.rows) do assert(row.point==nil and row.locationCount==0 and not row.requiresLocationChoice) end
assert(search(catalog,"floor IS KNOWN").total==0,"Published metadata must not impersonate an active-world floor")
print("PASS actual PKSZ discover, explicit enable, 794 searchable unlocated references, 810 rows, 9 unknown floors")

local repeated=refresh(community,loaded.cache,{pkszth=true})
assert(repeated.ledger[1].status=="not_modified" and repeated.cache.pkszth.signature==partition.signature)
before=reads
local hidden=refresh(community,repeated.cache,{},nil,{nowMs=2000})
assert(#hidden.partitions==0 and hidden.cache.pkszth and reads==before)
assert(search(finish(Catalog.buildJob(hidden.partitions,catalog)),"Kept stockroom").total==0)
local function offline() return nil,"offline" end
local restored=refresh(community,hidden.cache,{pkszth=true},offline,{nowMs=3000})
assert(#restored.partitions==1 and #restored.partitions[1].records==794)
assert(search(finish(Catalog.buildJob(restored.partitions)),"Kept stockroom").total>0)
local revoked=refresh(community,restored.cache,{pkszth=true},offline,{revoked={pkszth="Permission withdrawn"}})
assert(revoked.cache.pkszth==nil and #revoked.partitions==0,"Revocation must purge retained community data")
local mixed=refresh(external,nil,{pkszth=true,knoxtoolkit=true,pzwiki=true})
assert(#mixed.partitions==3)
local lineages={}
for _,value in ipairs(mixed.partitions) do lineages[value.manifest.lineageId]=true end
assert(lineages["tanpopo:pkszth:hand-authored"] and lineages.pzwiki and lineages["pz-game-and-pzwiki"])
local combined=finish(Catalog.buildJob(mixed.partitions))
assert(search(combined,"Kept stockroom").total>0)
assert(Catalog.count(combined)==953,"Independent reference IDs must not overwrite another publisher's records")
print("PASS actual PKSZ no-op refresh, disable, query removal, offline retained reuse, revocation purge, three-provider composition")
return "PASS installed reference-only community adapter lifecycle"
