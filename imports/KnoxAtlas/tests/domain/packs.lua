local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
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

test("four discovered providers preserve local facts, private notes, and mirror lineage",function()
    local manifests={manifest("alpha"),manifest("beta"),manifest("gamma"),manifest("mirror")}
    manifests[4].lineageId=manifests[1].lineageId
    local registry=assert(Json.encode({schema=1,providers=manifests}))
    local discovered=finish(Packs.discoverJob({"fixture-mod"},function(_,path) equal(path,Packs.manifestPath); return registry end,"42.fixture"))
    equal(#discovered.manifests,4)
    local h=harness(discovered.manifests,{{records={record(nil,"Alpha")}}, {records={record(nil,"Beta")}}, {records={record(nil,"Gamma")}}, {records={record(nil,"Mirror")}}})
    local result=h:run()
    local partitions={{sourceId="local_game",manifest={sourceClass="local",lineageId="native"},records={{id="item:Fixture.Hammer",kind="item",name="Native hammer",properties={weight=1},claims={{evidence="definition",applicability="matched",sourceId="local_game",lineageId="native"}}}}},
        {sourceId="knoxatlas:private",manifest={lineageId="private"},records={{id="waypoint:personal",kind="waypoint",name="My safe house",properties={note="Private note"},claims={{evidence="annotation",applicability="matched",sourceId="knoxatlas:private",lineageId="private"}}}}}}
    for _,p in ipairs(result.partitions) do partitions[#partitions+1]=p end
    local catalog=finish(Catalog.buildJob(partitions))
    equal(Catalog.resolve(catalog,"item:Fixture.Hammer").properties.weight,1)
    equal(Catalog.resolve(catalog,"item:Fixture.Hammer").name,"Native hammer")
    equal(Catalog.resolve(catalog,"waypoint:personal").properties.note,"Private note")
    local lineage={}
    for _,claim in ipairs(Catalog.resolve(catalog,"item:Fixture.Hammer").claims) do
        if claim.sourceId~="local_game" then equal(claim.evidence,"annotation"); assert(claim.lineageId~="forged"); lineage[claim.lineageId]=true end
    end
    local count=0; for _ in pairs(lineage) do count=count+1 end; equal(count,3,"Mirror cannot add independent lineage")
    h.config.alpha.precedence="supplementary"
    local mixed=h:run(result.cache,{reason="interval",nowMs=2000})
    partitions[3]=mixed.partitions[1]
    local preferred=finish(Catalog.buildJob(partitions,catalog))
    equal(Catalog.resolve(preferred,"item:Fixture.Hammer").name,"Alpha")
    equal(Catalog.resolve(preferred,"item:Fixture.Hammer").properties.weight,1)
end)

test("validated snapshots supply directed roads to the actual route graph",function()
    local h=harness({manifest("roads")},{{roads={road("main")}}})
    local result=h:run(); equal(#result.roads,1); equal(#result.partitions[1].roads,1)
    local accepted=result.roads[1]
    equal(accepted.points[1].mapId,"active-profile"); equal(accepted.sourceId,"roads"); equal(accepted.properties.direction,"forward")
    local graph=finish(Routing.graphJob(result.roads,{spatialCellSize=16}))
    equal(#graph.edgeIds,1,"Forward-only snapshot must produce one directed edge")
    local plan=assert(Routing.newPlan({{id="destination",target={x=10,y=0,z=0,mapId="active-profile"}}},{mode="fixed",point={x=0,y=0,z=0,mapId="active-profile"}},
        {objective="shortest",maxSnapDistance=1,arrivalRadiusTiles=0.1,alternativeCount=0},{id="fixture-world"}))
    local route=finish(Routing.calculateJob(graph,plan,{})); equal(route.feasible,true)
    equal(route.distanceTiles,10,"Independent straight road length")
    equal(route.expectedSeconds,20,"Independent declared travel time")
end)

test("exact active lot identities use the current tile frame and preserve their unverified layer",function()
    local m=manifest("frames");m.coordinateSpec.mapId="Muldraugh, KY"
    m.compatibility.maps={"Muldraugh, KY","ExactModMap"}
    local place=record("place:source-frame","Layer landmark",5);place.point.mapId="ExactModMap"
    place.approach={x=4,y=0,z=0,mapId="ExactModMap"}
    local way=road("layer",{{x=0,y=0,z=0,mapId="Muldraugh, KY"},{x=10,y=0,z=0,mapId="Muldraugh, KY"}})
    local h=harness({m},{{records={place},roads={way}}})
    local accepted=h:run(nil,{activeMaps={"Muldraugh, KY","ExactModMap"},mapId="current-world"})
    local value=accepted.partitions[1].records[1]
    equal(value.point.x,5);equal(value.point.y,0);equal(value.point.z,0);equal(value.point.mapId,"current-world")
    equal(value.approach.mapId,"current-world")
    for _,claim in ipairs(value.claims) do
        equal(claim.evidence,"annotation");equal(claim.conditions.sourceMapId,"ExactModMap")
        equal(claim.conditions.sourceLayerId,"ExactModMap");equal(claim.conditions.layerApplicability,"unverified")
        equal(claim.conditions.sourceApproach.sourceLayerId,"ExactModMap")
    end
    local r=accepted.roads[1]
    equal(r.points[1].mapId,"current-world");equal(r.provenance.sourceMapId,"Muldraugh, KY")
    equal(r.provenance.sourceLayerId,"Muldraugh, KY");equal(r.provenance.layerApplicability,"unverified")
    local graph=finish(Routing.graphJob(accepted.roads,{}))
    local plan=assert(Routing.newPlan({{id="end",target={x=10,y=0,z=0,mapId="current-world"}}},
        {mode="fixed",point={x=0,y=0,z=0,mapId="current-world"}},
        {objective="shortest",maxSnapDistance=1,arrivalRadiusTiles=0.1,alternativeCount=0},{id="frame-contract"}))
    local route=finish(Routing.calculateJob(graph,plan,{}))
    equal(route.feasible,true);equal(route.distanceTiles,10)
    local refreshed=h:run(accepted.cache,{reason="interval",nowMs=2000,activeMaps={"Muldraugh, KY","ExactModMap"},mapId="current-world"})
    equal(refreshed.partitions[1].records[1].claims[1].conditions.sourceMapId,"ExactModMap")
end)

test("frame normalization cannot guess aliases, bypass layer bounds, or join different declared layers",function()
    for _,id in ipairs({"Muldraugh","muldraugh, ky","Exactmodmap","ExactMod","InactiveMap"}) do
        local m=manifest("bad-frame");m.coordinateSpec.mapId=id;m.compatibility.maps={"Muldraugh, KY"}
        local h=harness({m},{{roads={road("bad",{{x=0,y=0,z=0},{x=10,y=0,z=0}})}}})
        local value=h:run(nil,{activeMaps={"Muldraugh, KY","ExactModMap"}})
        equal(#value.roads,0);equal(value.ledger[1].status,"error")
    end
    local m=manifest("bound-frame");m.coordinateSpec.mapId="ExactModMap"
    local h=harness({m},{{roads={road("outside",{{x=0,y=0,z=0},{x=10,y=0,z=0}})}}})
    local bounded=h:run(nil,{activeMaps={"FixtureMap","ExactModMap"},mapBounds={ExactModMap={minX=0,minY=-1,maxX=5,maxY=1}}})
    equal(#bounded.roads,0);equal(bounded.ledger[1].status,"error")
    local mixed=harness({m},{{roads={road("mixed",{{x=0,y=0,z=0,mapId="FixtureMap"},{x=10,y=0,z=0,mapId="ExactModMap"}})}}})
    local rejected=mixed:run(nil,{activeMaps={"FixtureMap","ExactModMap"}})
    equal(#rejected.roads,0);equal(rejected.ledger[1].status,"error")
    local pixels=manifest("pixels");pixels.coordinateSpec.frame="pixels"
    local invalid=harness({pixels},{{roads={road("pixels")}}}):run()
    equal(#invalid.roads,0);equal(invalid.ledger[1].status,"quarantined")
    local unverified=manifest("unverified-alias");unverified.compatibility.verified=false
    local alias=harness({unverified},{{roads={road("alias")}}}):run()
    equal(#alias.roads,0);equal(alias.ledger[1].status,"error")
end)

test("domain toggles filter fields and roads while preserving the retained generation",function()
    local h=harness({manifest("alpha")},{{records={record(nil,"Hammer",5)},roads={road("main")}}})
    local first=h:run(); equal(#first.cache.alpha.records,1); equal(#first.cache.alpha.roads,1)
    h.config.alpha.domains={"labels"}; h.config.alpha.policy="manual"
    local labels=h:run(first.cache,{reason="interval",nowMs=2000})
    equal(h.reads,1); equal(#labels.roads,0); equal(#labels.partitions[1].records,1)
    equal(labels.partitions[1].records[1].name,"Hammer"); equal(labels.partitions[1].records[1].properties.weight,nil)
    equal(labels.partitions[1].records[1].point,nil); equal(labels.partitions[1].records[1].claims[1].point,nil)
    equal(labels.cache.alpha.records[1].point.x,5); equal(#labels.cache.alpha.roads,1)
    h.config.alpha.domains={"classifications"}
    local classes=h:run(labels.cache,{reason="interval",nowMs=3000})
    equal(classes.partitions[1].records[1].properties.category,"Tools"); equal(classes.partitions[1].records[1].name,"item:Fixture.Hammer")
    h.config.alpha.domains={}; local none=h:run(classes.cache); equal(h.reads,1); equal(#none.partitions[1].records,0)
    h.config.alpha.enabled=false; local disabled=h:run(none.cache)
    equal(#disabled.partitions,0); assert(disabled.cache.alpha); equal(h.reads,1)
    h.config.alpha.enabled=true; h.config.alpha.domains={"roads"}
    local restored=h:run(disabled.cache,{reason="interval",nowMs=4000}); equal(#restored.roads,1); equal(h.reads,1)
    local decoded=assert(Json.decode(assert(Json.encode(restored.cache))),"Retained cache must persist as data-only JSON")
    assert(Json.isArray(decoded.alpha.relations)); assert(Json.isArray(decoded.alpha.records)); assert(Json.isArray(decoded.alpha.roads))
end)

test("manual, on-load stale, interval, and combined policies run independently",function()
    local ms={manifest("manual"),manifest("load"),manifest("interval"),manifest("combined")}
    local h=harness(ms,{{records={record()}},{records={record()}},{records={record()}},{records={record()}}})
    h.config.manual.policy="manual"; h.config.load.policy="on_load"; h.config.interval.policy="interval"; h.config.combined.policy="combined"
    for _,c in pairs(h.config) do c.intervalHours=1 end
    local load=h:run(nil,{reason="on_load",nowMs=0}); equal(h.reads,2); assert(load.cache.load and load.cache.combined); equal(load.cache.manual,nil)
    local fresh=h:run(load.cache,{reason="on_load",nowMs=3599999,checks=load.checks}); equal(h.reads,2)
    local interval=h:run(fresh.cache,{reason="interval",nowMs=3600000,checks=fresh.checks}); equal(h.reads,4)
    assert(interval.cache.interval); equal(interval.cache.manual,nil)
    h:run(interval.cache,{reason="manual",nowMs=3600001,selectedSourceIds={"manual"},checks=interval.checks}); equal(h.reads,5)
end)

test("provider cooldown constrains manual refresh and first-failure retries",function()
    local m=manifest("alpha"); m.refresh={minimumIntervalSeconds=7200}
    local h=harness({m},{{records={record()}}}); h.config.alpha.intervalHours=1
    local first=h:run(nil,{nowMs=0}); equal(first.ledger[1].effectiveIntervalHours,2); equal(first.ledger[1].nextAllowedAtMs,7200000)
    local encoded=assert(Json.decode(assert(Json.encode(first.cache)))); assert(Json.isArray(encoded.alpha.roads),"Empty roads remain an array")
    local cooldown=h:run(first.cache,{nowMs=1,reason="revalidate",checks=first.checks}); equal(h.reads,1); equal(cooldown.ledger[1].status,"cooldown")
    h.files[m.segments[1]]="{"; local broken=h:run(first.cache,{nowMs=7200000,checks=cooldown.checks}); equal(h.reads,2); equal(broken.ledger[1].status,"error")
    h:run(broken.cache,{nowMs=7200001,checks=broken.checks}); equal(h.reads,2)
    local fresh=harness({m},{{records={record()}}}); fresh.files[m.segments[1]]="{"
    local failedFirst=fresh:run(nil,{nowMs=0}); equal(failedFirst.cache.alpha,nil); equal(failedFirst.checks.alpha.lastAttemptAtMs,0)
    fresh:run(nil,{nowMs=1,checks=failedFirst.checks}); equal(fresh.reads,1)
    local rollback=h:run(first.cache,{nowMs=-1,checks=first.checks}); equal(h.reads,2); equal(#rollback.partitions,1)
end)

test("malformed, empty, oversized, changed-schema, and older refreshes keep valid data",function()
    local m=manifest("alpha"); local h=harness({m},{{records={record(nil,"Good")}}}); local prior=h:run()
    local signature=prior.cache.alpha.signature
    for _,bytes in ipairs({"{",'{"records":[]}','{"records":{}}','{"records":[{"id":"item:Bad","kind":"item","name":"Bad","point":{"x":1,"y":1}}]}',string.rep(" ",100).."{}"}) do
        h.files[m.segments[1]]=bytes
        local result=h:run(prior.cache,{maxBytes=64,nowMs=2000})
        equal(result.ledger[1].status,"error"); equal(result.cache.alpha.signature,signature); equal(result.partitions[1].records[1].name,"Good")
    end
    m.effectiveDate="2020-01-01"; h.files[m.segments[1]]=assert(Json.encode({records={record(nil,"Old")}}))
    local older=h:run(prior.cache,{nowMs=3000}); equal(older.ledger[1].status,"error"); equal(older.ledger[1].datasetDate,"2026-11-08")
    equal(older.cache.alpha.checkedAtMs,1000); assert(older.ledger[1].reason:find("Older",1,true))
    m.effectiveDate="2026-11-08"; m.schema=2
    local future=h:run(prior.cache); equal(#future.partitions,0); equal(future.cache.alpha.signature,signature)
end)

test("rights revocation purges public cache while disable and quarantine retain it",function()
    local m=manifest("alpha"); local h=harness({m},{{records={record()}}}); local initial=h:run()
    local wrong=clone(m); wrong.compatibility.builds={"other-build"}; h.manifests={wrong}
    local quarantined=h:run(initial.cache); equal(#quarantined.partitions,0); assert(quarantined.cache.alpha)
    wrong.compatibility.builds={"42.fixture"}; wrong.compatibility.maps={"DifferentMap"}
    local mapMismatch=h:run(initial.cache); equal(#mapMismatch.partitions,0); assert(mapMismatch.cache.alpha)
    h.manifests={m}; local revoked=h:run(initial.cache,{revoked={alpha="Access revoked"}})
    equal(revoked.cache.alpha,nil); equal(#revoked.partitions,0)
    local denied=clone(m); denied.cache.retentionAllowed=false; h.manifests={denied}
    equal(h:run(initial.cache).cache.alpha,nil)
    local registry=assert(Json.encode({providers={denied}}))
    local discovery=finish(Packs.discoverJob({"fixture-mod"},function() return registry end,"42.fixture"))
    assert(discovery.revoked.alpha); equal(#discovery.manifests,0)
end)

test("offline cached records remain usable and revalidation preserves dataset age",function()
    local m=manifest("alpha"); local h=harness({m},{{records={record()}}}); local initial=h:run()
    local same=h:run(initial.cache,{nowMs=9000}); equal(same.ledger[1].status,"not_modified"); equal(same.cache.alpha.checkedAtMs,9000)
    equal(same.cache.alpha.manifest.effectiveDate,"2026-11-08")
    h.files={}; local offline=h:run(same.cache,{nowMs=10000}); equal(offline.ledger[1].status,"error"); equal(#offline.partitions,1)
    h.manifests={}; local absent=h:run(offline.cache,{nowMs=11000}); equal(#absent.partitions,1); equal(absent.partitions[1].records[1].name,"Snapshot hammer")
end)

test("unknown compatibility stays annotation and reserved source IDs are blocked",function()
    local m=manifest("alpha"); m.compatibility={verified=false,builds={},maps={}}
    local h=harness({m},{{records={record()}}}); local result=h:run()
    for _,c in ipairs(result.partitions[1].records[1].claims) do equal(c.evidence,"annotation"); equal(c.sourceId,"alpha"); equal(c.lineageId,"lineage:alpha"); equal(c.applicability,"unknown"); equal(c.observedGameHours,nil) end
    for _,id in ipairs({"local_game","local_streets","local:observations","knoxatlas:private","knoxatlas:private-memory"}) do
        m.providerId=id; local bytes=assert(Json.encode({providers={m}}))
        local discovery=finish(Packs.discoverJob({"mod"},function() return bytes end,"42.fixture")); equal(#discovery.manifests,0)
    end
end)

test("road intake validates floors, maps, directions, costs, geometry bounds, and unknown grade",function()
    local m=manifest("alpha"); local h=harness({m},{{roads={road("one")}}}); local initial=h:run()
    local variants={
        road("bad",{{x=0,y=0,z=0},{x=1,y=0,z=1}}),
        road("bad",{{x=0,y=0,z=0,mapId="unknown"},{x=1,y=0,z=0,mapId="unknown"}}),
        road("bad",nil,"sideways"),road("bad",{{x=0,y=0,z=0},{x=1001,y=0,z=0}})
    }
    local negative=road("bad"); negative.properties.riskPerTile=-1; variants[#variants+1]=negative
    for _,value in ipairs(variants) do
        h.files[m.segments[1]]=assert(Json.encode({roads={value}})); local result=h:run(initial.cache,{nowMs=2000})
        equal(result.ledger[1].status,"error"); equal(result.roads[1].id,initial.roads[1].id)
    end
    local unknown=road("unknown",{{x=0,y=0},{x=10,y=0}}); h.files[m.segments[1]]=assert(Json.encode({roads={unknown}}))
    local result=h:run(initial.cache,{nowMs=3000}); equal(result.ledger[1].status,"ready"); equal(result.roads[1].points[1].z,nil)
    equal(result.roads[1].properties.gradeConfidence,"unknown"); equal(result.roads[1].properties.level,"unknown")
    m.compatibility.verified=false
    local unverified=h:run(initial.cache,{nowMs=4000}); equal(unverified.ledger[1].status,"error"); equal(#unverified.roads,1)
end)

test("all three adapters are data formats and yield the same safe provenance",function()
    local a,b,c=manifest("canonical"),manifest("geo","geojson"),manifest("wiki","wiki_export")
    local h=harness({a,b,c},{{records={record()}},{features={{type="Feature",id="point",geometry={type="Point",coordinates={1,2,-1}},properties={name="Basement",mapId="active_world"}}}},
        {pages={{pageid=1,title="Reference",description="Plain reference",revid=12}}}})
    local result=h:run(); equal(#result.partitions,3); equal(result.cache.geo.records[1].point.z,-1)
    equal(result.cache.wiki.records[1].properties.revision,12)
    for _,partition in ipairs(result.partitions) do equal(partition.records[1].claims[1].sourceId,partition.sourceId); equal(partition.records[1].claims[1].evidence,"annotation") end
end)

test("checksum changes cover segment content and partial multi-segment refresh is atomic",function()
    local m=manifest("alpha"); local h=harness({m},{{records={record(nil,"Before")}}}); local first=h:run()
    h.files[m.segments[1]]=assert(Json.encode({records={record(nil,"After")}})); local changed=h:run(first.cache,{nowMs=2000})
    assert(changed.cache.alpha.signature~=first.cache.alpha.signature)
    m.segments[2]="media/knoxatlas/missing.json"
    local partial=h:run(changed.cache,{nowMs=3000}); equal(partial.ledger[1].status,"error"); equal(partial.cache.alpha.signature,changed.cache.alpha.signature)
    equal(partial.partitions[1].records[1].name,"After")
    m.segments={{path=m.segments[1],checksum="wrong"}}; equal(h:run(changed.cache,{nowMs=4000}).ledger[1].status,"error")
end)

test("cancelled cooperative reads close their child job without publishing",function()
    local m=manifest("alpha"); local cancelled=false; local reads=0
    local task=Packs.refreshJob({m},nil,{enabled=true,config={alpha={enabled=true}},build="42.fixture",mapId="active-profile",activeMaps={"FixtureMap"},
        readModFileJob=function() return {step=function() reads=reads+1; return {done=false} end,cancel=function() cancelled=true end} end})
    for _=1,200 do task.step(17); if reads>0 then break end end
    assert(reads>0); task.cancel(); equal(cancelled,true)
    local result=task.step(17); equal(result.done,true); assert(result.error); equal(result.result,nil)
end)

test("provider JSON cannot execute code, ignore trailing payload, or traverse paths",function()
    local m=manifest("alpha"); local h=harness({m},{{records={record()}}}); local initial=h:run()
    for _,bytes in ipairs({'return {records={}}','{"records":[]} os.execute("false")','{"records":[{"id":"item:x","kind":"item","name":"x","properties":{"a":1,"a":2}}]}'}) do
        h.files[m.segments[1]]=bytes; local result=h:run(initial.cache); equal(result.ledger[1].status,"error"); equal(#result.partitions,1)
    end
    m.segments={"media/knoxatlas/../private.json"}; local before=h.reads
    equal(h:run(initial.cache).ledger[1].status,"error"); equal(h.reads,before)
    local hostile=setmetatable({schema=1},{__index=function() error("Executable metatable accessed") end})
    local invalid=finish(Packs.discoverJob({"mod"},function() return '{"providers":[null]}' end,"42.fixture")); equal(#invalid.manifests,0)
    assert(not Json.encode(hostile))
end)

test("shipped reference packs load independently and together without fabricated map applicability",function()
    local directory=root.."/Contents/mods/KnoxAtlas/42/"
    local function read(_,path)
        if type(readFixture)=="function" then
            local name=assert(path:match("^media/knoxatlas/([A-Za-z0-9_.-]+)$"),"Unexpected packaged fixture path")
            return readFixture(name)
        end
        local file=io.open(directory..path,"rb"); if not file then return nil,"not_found" end
        local bytes=file:read("*a"); file:close(); return bytes
    end
    local discovery=finish(Packs.discoverJob({"KnoxAtlas"},read,"42.fixture")); assert(#discovery.manifests>=2)
    for _,selected in ipairs({{knoxtoolkit=true},{pzwiki=true},{knoxtoolkit=true,pzwiki=true}}) do
        local result=finish(Packs.refreshJob(discovery.manifests,nil,{enabled=selected,readModFile=read,reason="manual",nowMs=1000,build="42.fixture",mapId="fixture-map",activeMaps={"FixtureMap"}}))
        local expected=selected.knoxtoolkit and selected.pzwiki and 2 or 1; equal(#result.partitions,expected)
        for _,partition in ipairs(result.partitions) do assert(#partition.records>0); for _,value in ipairs(partition.records) do
            equal(value.point,nil); for _,claim in ipairs(value.claims) do equal(claim.applicability,"unknown"); equal(claim.evidence,"annotation") end
        end end
        assert(Json.encode(result.cache))
    end
end)

test("malformed claim metadata cannot poison the downstream catalog",function()
    local m=manifest("alpha"); local h=harness({m},{{records={record()}}}); local first=h:run()
    for _,patch in ipairs({{certainty={}},{effectiveDate={}},{locationRef={}},{point={x=1,y=1,z=0,mapId="outside"}}}) do
        local value=record(); value.claims={patch}; h.files[m.segments[1]]=assert(Json.encode({records={value}}))
        local result=h:run(first.cache,{nowMs=2000}); equal(result.ledger[1].status,"error")
        assert(finish(Catalog.buildJob(result.partitions)))
    end
    local value=record(); value.claims={{evidenceClass="possible_source",conditions={{field="weather",value="rain"}},point={x=9,y=8,z=-1,mapId="active_world"}}}
    h.files[m.segments[1]]=assert(Json.encode({records={value}})); local result=h:run(first.cache,{nowMs=3000})
    equal(result.ledger[1].status,"ready"); equal(result.partitions[1].records[1].claims[1].point.x,9)
    equal(result.partitions[1].records[1].claims[1].conditions.reportedConditions[1].field,"weather")
    assert(finish(Catalog.buildJob(result.partitions)))
end)

test("automatic retries back off while manual checks still honor the provider minimum",function()
    local m=manifest("alpha"); local h=harness({m},{{records={record()}}}); h.config.alpha.policy="combined"
    h.files[m.segments[1]]="{"
    local first=h:run(nil,{reason="interval",nowMs=0}); equal(first.checks.alpha.retryAtMs,60000)
    local deferred=h:run(nil,{reason="interval",nowMs=59999,checks=first.checks}); equal(h.reads,1); equal(deferred.ledger[1].status,"backoff")
    local second=h:run(nil,{reason="interval",nowMs=60000,checks=deferred.checks}); equal(h.reads,2); equal(second.checks.alpha.retryAtMs,180000)
    h.files[m.segments[1]]=assert(Json.encode({records={record()}}))
    local manual=h:run(nil,{reason="manual",nowMs=60001,checks=second.checks}); equal(h.reads,3); equal(manual.ledger[1].status,"ready")
    equal(manual.checks.alpha.failureCount,0); equal(manual.checks.alpha.retryAtMs,nil)
end)

test("declared coverage gaps and provider byte limits are explicit",function()
    local m=manifest("alpha"); m.domains=nil
    local h=harness({m},{{records={record()}}}); local legacy=h:run()
    assert(legacy.cache.alpha.coverage.reason); equal(legacy.cache.alpha.coverage.complete,false)
    m.domains={"roads"}; local mismatch=h:run(legacy.cache,{nowMs=2000})
    equal(mismatch.cache.alpha.coverage.unclassifiedRecords,1); assert(mismatch.cache.alpha.coverage.domainGap)
    equal(#mismatch.partitions[1].records,0)
    m.cache.maxBytes=32; local limited=h:run(legacy.cache,{nowMs=3000}); equal(limited.ledger[1].status,"error")
    equal(limited.cache.alpha.signature,legacy.cache.alpha.signature)
end)

test("cached geometry from a different active map identity is never rebound silently",function()
    local m=manifest("alpha"); local h=harness({m},{{records={record(nil,"Located",5)},roads={road("main")}}})
    local first=h:run()
    local changed=h:run(first.cache,{reason="interval",nowMs=2000,mapId="different-profile"})
    equal(#changed.partitions,0); equal(#changed.roads,0); assert(changed.cache.alpha)
    local refreshed=h:run(first.cache,{reason="manual",nowMs=3000,mapId="different-profile"})
    equal(refreshed.roads[1].points[1].mapId,"different-profile")
end)

test("manifest metadata cannot poison catalog IDs or override explicit player activation",function()
    local m=manifest("alpha"); m.enabled=false; m.sourceClass="local"; m.localGame=true; m.fieldPrecedence={definition=99999}
    local h=harness({m},{{records={record()}}}); local first=h:run()
    local catalog=finish(Catalog.buildJob(first.partitions)); assert(Catalog.resolve(catalog,"item:Fixture.Hammer"))
    equal(first.partitions[1].manifest.sourceClass,"external_snapshot"); equal(first.partitions[1].manifest.fieldPrecedence.definition,500)
    for _,patch in ipairs({{lineageId=string.rep("x",257)},{effectiveDate={}},{name={}}}) do
        local changed=clone(m); for key,value in pairs(patch) do changed[key]=value end; h.manifests={changed}
        local result=h:run(first.cache,{nowMs=2000}); equal(#result.partitions,0); equal(result.ledger[1].status,"quarantined")
    end
end)

test("cross-source relations survive while unselected owned endpoints remain filtered",function()
    local m=manifest("alpha")
    local records={record("distribution:alpha","Tools"),record("location_class:alpha","Kitchen")}
    records[1].kind="distribution"; records[1].domain="definitions"
    records[2].kind="location_class"; records[2].domain="locations"
    records[2].properties={selector="room_type",targetKind="room",roomType="kitchen"}
    local function relation(id,from,to,domain)
        return {id=id,from=from,to=to,kind="possible_source",domain=domain,claim={evidence="possible_source"}}
    end
    local h=harness({m},{{records=records,relations={
        relation("native-reference","item:Base.Hammer","distribution:alpha","definitions"),
        relation("unknown-reference","item:Unknown","distribution:alpha","definitions"),
        relation("owned-location","distribution:alpha","location_class:alpha","locations"),
        relation("excluded-domain","item:Base.Hammer","distribution:alpha","roads")}}})
    h.config.alpha.domains={"definitions"}
    local definitions=h:run()
    equal(#definitions.partitions[1].records,1); equal(#definitions.partitions[1].relations,2)
    equal(definitions.partitions[1].relations[1].from,"item:Base.Hammer")
    local native={sourceId="local_game",manifest={sourceClass="local",lineageId="native"},records={record("item:Base.Hammer","Native hammer")}}
    native.records[1].claims={{evidence="definition",applicability="matched"}}
    local catalog=finish(Catalog.buildJob({native,definitions.partitions[1]}))
    local outgoing=0
    for _ in Catalog.relations(catalog,"item:Base.Hammer") do outgoing=outgoing+1 end
    equal(outgoing,1); equal(catalog.coverage.unresolvedRelations,1)
    h.config.alpha.domains={"locations"}
    local locations=h:run(definitions.cache,{nowMs=2000})
    equal(#locations.partitions[1].records,1); equal(#locations.partitions[1].relations,0)
    equal(locations.partitions[1].records[1].properties.selector,"room_type")
    equal(locations.partitions[1].records[1].properties.targetKind,"room")
    equal(locations.partitions[1].records[1].properties.roomType,"kitchen")
end)

test("regional source policy keeps declared regions and removes unknown records and roads",function()
    local north=record("place:north","North label",5);north.properties.region="north"
    local south=record("place:south","South label",10);south.properties.regionId="south"
    local unknown=record("place:unknown","Unknown label",15)
    local northRoad=road("north");northRoad.properties.regionId="north"
    local southRoad=road("south");southRoad.properties.regionId="south"
    local h=harness({manifest("regional")},{{records={north,south,unknown},roads={northRoad,southRoad},relations={
        {id="r:within",from="place:north",to="place:north",kind="near",domain="locations"},
        {id="r:cross",from="place:north",to="place:south",kind="near",domain="locations"},
        {id="r:unknown",from="place:north",to="native:unknown",kind="near",domain="locations"}}}})
    local all=h:run();equal(#all.partitions[1].records,3)
    h.config.regional.regions={"north"}
    local restricted=h:run(all.cache,{reason="interval",nowMs=2000})
    equal(#restricted.partitions[1].records,1);equal(restricted.partitions[1].records[1].id,"place:north")
    equal(#restricted.roads,1);equal(restricted.roads[1].properties.regionId,"north")
    equal(#restricted.partitions[1].relations,1)
    equal(#restricted.cache.regional.records,3,"Filtering cannot remove retained provider content")
    equal(table.concat(restricted.ledger[1].knownRegions,","),"north,south")
    equal(restricted.ledger[1].effectiveAllowedRegions[1],"north")
    h.config.regional.regions={}
    local none=h:run(restricted.cache,{reason="interval",nowMs=3000})
    equal(#none.partitions[1].records,0);equal(#none.roads,0)
    h.config.regional.regions=nil
    equal(#h:run(none.cache,{reason="interval",nowMs=4000}).partitions[1].records,3)
end)

test("per-field label preference does not promote evidence or native properties",function()
    local m=manifest("labels");local r=record(nil,"Preferred label")
    local h=harness({m},{{records={r}}})
    h.config.labels.fieldPrecedence={labels="preferred",definition="preferred",placement="preferred"}
    local active=h:run()
    local native={sourceId="local_game",manifest={sourceClass="local",lineageId="game"},records={record(nil,"Native label",20)}}
    native.records[1].properties.weight=1
    local catalog=finish(Catalog.buildJob({native,active.partitions[1]}))
    local value=Catalog.resolve(catalog,r.id)
    equal(value.name,"Preferred label");equal(value.properties.weight,1);equal(value.point.x,20)
    for _,claim in ipairs(value.claims) do if claim.sourceId=="labels" then equal(claim.evidence,"annotation") end end
    equal(active.ledger[1].fieldPolicyOrigins.labels,"field")
    equal(active.ledger[1].effectiveFieldPrecedence.labels,"preferred")
end)

test("regional builtin views retain packed relations with a restricted endpoint filter",function()
    local Data=require "KnoxAtlas/CatalogData"
    local a,b=record("place:a","A"),record("place:b","B")
    a.properties.regionId="north";b.properties.regionId="south"
    local builder=Data.builder()
    builder.add({id="r:cross",from="place:a",to="place:b",kind="near",domain="locations"})
    local builtin={signature="packed-fixture",records={a,b},roads={},domains={"definitions","labels","locations","classifications"},
        relationData=builder.store,coverage={state="fixture"}}
    local m=manifest("packed")
    local h=harness({m},{{}});h.config.packed.regions={"north"}
    local refreshed=h:run(nil,{builtinSnapshot=function() return builtin end})
    local active=refreshed.partitions[1]
    equal(#active.records,1);equal(active.records[1].id,"place:a")
    equal(active.recordSignature,nil,"Restricted view cannot reuse an unrestricted record cache")
    equal(active.relationData,builtin.relationData);equal(active.relationFilter.selected["place:a"],true)
    equal(active.relationFilter.selected["place:b"],nil);equal(active.relationFilter.regionsRestricted,true)
end)

test("region aliases agree exactly and region selectors retain at most 512 identifiers",function()
    local SourcePolicy=require "KnoxAtlas/SourcePolicy"
    equal(SourcePolicy.region({properties={region="north"}}),"north")
    equal(SourcePolicy.region({regionId="north",properties={region="north",regionId="north"}}),"north")
    equal(SourcePolicy.allowsRegion({"north"},{regionId="north",properties={region="south"}}),false)
    equal(SourcePolicy.allowsRegion({"north"},{properties={region={"north"}}}),false)
    local records={}
    for i=1,513 do records[i]={properties={region="region:"..i}} end
    local known,coverage=SourcePolicy.knownRegions({records=records})
    equal(#known,512);equal(coverage.partial,true);assert(coverage.reason)
    equal(SourcePolicy.allowsRegion({"region:513"},records[513]),true,"Selector discovery truncation cannot change explicit policy evaluation")
end)

print("Snapshot policies and data contracts. "..passed.." passed, "..failed.." failed")
assert(failed==0,tostring(failed).." snapshot checks failed")
