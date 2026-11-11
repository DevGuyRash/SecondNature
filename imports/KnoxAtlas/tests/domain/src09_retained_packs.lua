local root=arg and arg[1] or arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$") or "."
if package and package.path then
    package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end
local Packs=require "KnoxAtlas/Packs"
local Json=require "KnoxAtlas/Json"
local Catalog=require "KnoxAtlas/Catalog"
local Routing=require "KnoxAtlas/Routing"
local passed,failed=0,0
local function equal(actual,expected,message)
    assert(actual==expected,(message or "value")..". Expected "..tostring(expected)..", got "..tostring(actual))
end
local function test(name,body)
    local ok,error=pcall(body)
    if ok then passed=passed+1; print("PASS "..name) else failed=failed+1; print("FAIL "..name..". "..tostring(error)) end
end
local function finish(job,budget)
    for _=1,1000000 do
        local result=job.step(budget or 17)
        if result.done then assert(not result.error,result.error); return result.result end
    end
    error("Snapshot job did not terminate within its fixture work limit")
end
local function clone(value) return assert(Json.decode(assert(Json.encode(value)))) end
local function manifest(id,adapter)
    return {schema=1,providerId=id,lineageId="lineage:"..id,datasetVersion="revision-1",manifestChecksum="manifest-"..id,
        attribution="Synthetic test author",license="Synthetic fixture permission",accessStatus="approved",cache={retentionAllowed=true},
        coordinateSpec={frame="pz-world-tiles",mapId="active_world",bounds={minX=-100,minY=-100,maxX=1000,maxY=1000}},
        compatibility={builds={"42.fixture"},maps={"FixtureMap"},verified=true},effectiveDate="2026-11-08",adapter=adapter or "canonical",
        domains={"definitions","labels","locations","classifications","references","roads"},modId="fixture-mod",segments={"media/knoxatlas/"..id..".json"}}
end
local function record(id,name,x)
    return {id=id or "item:Fixture.Hammer",kind="item",name=name or "Snapshot hammer",properties={category="Tools",weight=99},
        point=x and {x=x,y=0,z=0,mapId="active_world"} or nil,claims={{sourceId="knoxatlas:private",lineageId="forged",evidence="observation",applicability="matched",observedGameHours=100}}}
end
local function road(id,points,direction)
    return {id=id,kind="road",name="Fixture road",geometry=points or {{x=0,y=0,z=0},{x=10,y=0,z=0}},direction=direction or "forward",width=4,
        properties={surface="paved",class="local",secondsPerTile=2,fuelPerTile=0.1,riskPerTile=0},widthConfidence="declared"}
end
local function harness(manifests,data)
    local h={manifests=manifests,files={},reads=0,config={}}
    for i,m in ipairs(manifests) do h.files[m.segments[1]]=assert(Json.encode(data[i])); h.config[m.providerId]={enabled=true,policy="manual"} end
    function h:run(previous,overrides)
        local policy={enabled=true,config=self.config,reason="manual",nowMs=1000,build="42.fixture",mapId="active-profile",activeMaps={"FixtureMap"},
            readModFile=function(_,path) self.reads=self.reads+1; return self.files[path],self.files[path]==nil and "not_found" or nil end}
        for k,v in pairs(overrides or {}) do policy[k]=v end
        return finish(Packs.refreshJob(self.manifests,previous,policy))
    end
    return h
end

local function discovered(m)
    return finish(Packs.discoverJob({"fixture-mod"},function() return assert(Json.encode({providers=m})) end,"42.fixture"))
end
local function refreshRejected(h,previous,discovery,overrides)
    h.manifests=discovery.manifests
    local policy={quarantined=discovery.quarantined,revoked=discovery.revoked,nowMs=2000}
    for key,value in pairs(overrides or {}) do policy[key]=value end
    return h:run(previous,policy)
end

test("discovery quarantine uses only validated compatible retained data without segment reads",function()
    local m=manifest("alpha");local h=harness({m},{{records={record(nil,"Last valid",5)}}})
    local first=h:run();local bad=clone(m);bad.schema=2;bad.datasetVersion="rejected-v2"
    local discovery=discovered({bad});equal(#discovery.manifests,0)
    local reads=h.reads;local result=refreshRejected(h,first.cache,discovery)
    equal(h.reads,reads);equal(result.cache.alpha.signature,first.cache.alpha.signature)
    equal(result.partitions[1].records[1].name,"Last valid");equal(result.ledger[1].status,"stale")
    equal(result.ledger[1].retainedSnapshot.contributionState,"active")
    equal(result.checks.alpha.checkedAtMs,1000);equal(result.checks.alpha.lastAttemptAtMs,2000)
    equal(result.checks.alpha.lastError,"Unsupported provider manifest schema")
    local unvalidated=clone(first.cache);unvalidated.alpha.validated=nil
    local blocked=refreshRejected(h,unvalidated,discovery)
    equal(#blocked.partitions,0);equal(blocked.ledger[1].retainedSnapshot.contributionState,"inspection")
    equal(blocked.ledger[1].retainedSnapshot.reason,"The retained snapshot has not passed validation.")
    for _,policy in ipairs({{build="different-build"},{activeMaps={"different-map"}},{mapId="different-profile"}}) do
        local changed=refreshRejected(h,first.cache,discovery,policy)
        equal(#changed.partitions,0);equal(#changed.roads,0);equal(changed.ledger[1].retainedSnapshot.contributionState,"inspection")
    end
end)

test("scalar and null installed provider descriptors remain bounded data rejections",function()
    local result=discovered({1,true,Json.null,"invalid"})
    equal(#result.manifests,0);equal(#result.ledger,4)
    for _,row in ipairs(result.ledger) do equal(row.status,"invalid");equal(row.reason,"Unsupported provider manifest schema") end
end)

test("malformed descriptors cannot mask access retention attribution or license revocation",function()
    local m=manifest("alpha");local h=harness({m},{{records={record()}}});local first=h:run()
    for _,patch in ipairs({{accessStatus="revoked"},{cache={retentionAllowed=false}},{license=""},{attribution=""}}) do
        local bad=clone(m);bad.schema=2
        for key,value in pairs(patch) do bad[key]=value end
        local discovery=discovered({bad})
        assert(discovery.revoked.alpha);equal(discovery.quarantined.alpha,nil)
        local result=refreshRejected(h,first.cache,discovery,{checks=first.checks})
        equal(result.cache.alpha,nil);equal(result.checks.alpha,nil);equal(#result.partitions,0)
    end
end)

test("duplicate discovery identities cannot replace old data even with an approved candidate",function()
    local m=manifest("alpha");local h=harness({m},{{records={record(nil,"Last valid")}}});local first=h:run()
    local replacement=clone(m);replacement.datasetVersion="new-v2"
    local duplicate=clone(m);duplicate.schema=2;duplicate.datasetVersion="bad-v3"
    local discovery=discovered({replacement,duplicate});equal(#discovery.manifests,1)
    local reads=h.reads;local result=refreshRejected(h,first.cache,discovery)
    equal(h.reads,reads);equal(result.partitions[1].records[1].name,"Last valid")
    equal(result.cache.alpha.signature,first.cache.alpha.signature)
    equal(result.ledger[1].reason,"Duplicate provider identity in active packs")
    local empty=refreshRejected(h,{},discovery)
    equal(#empty.partitions,0);equal(empty.cache.alpha,nil)
end)

print(string.format("SRC-09 provider boundaries. %d passed, %d failed",passed,failed))
if failed>0 then error("SRC-09 provider boundary failures") end
