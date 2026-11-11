local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local App=require "KnoxAtlas/App"
local Query=require "KnoxAtlas/Query"
local Json=require "KnoxAtlas/Json"
local Storage=require "KnoxAtlas/Storage"
local Routing=require "KnoxAtlas/Routing"
local function equal(actual,expected,message)
    assert(actual==expected,(message or "value").." expected "..tostring(expected)..", got "..tostring(actual))
end
local function point(x,z) return {x=x,y=0,z=z or 0,mapId="fixture-map"} end
local function done(key,result)
    return {key=key,priority=3,step=function() return {done=true,result=result} end,cancel=function() end}
end
local function fixture()
    local files={}
    local storage=assert(Storage.new({read=function(path) return files[path],files[path] and nil or "not_found" end,
        write=function(path,text) files[path]=text;return true end,remove=function(path) files[path]=nil;return true end},{id="fixture-profile"}))
    local bridge={mods={},build="fixture-build",maps={"fixture-map"},mapRevision=0,sessionMs=0,
        identity={id="fixture-profile",world="fixture-world",generation="fixture-generation",maps="fixture-map",mods="fixture-mods",rules="fixture-rules"},
        records={{id="place:near",kind="place",name="Near",point=point(10),claims={{evidence="placement",applicability="matched",point=point(10)}}},
            {id="place:far",kind="place",name="Far",point=point(80),claims={{evidence="placement",applicability="matched",point=point(80)}}}}}
    function bridge:scope() return self.identity end
    function bridge:clock() return {sessionMs=self.sessionMs,wallMs=100000+self.sessionMs,gameHours=10} end
    function bridge:wallNow() return 100000+self.sessionMs end
    function bridge:advance() self.sessionMs=self.sessionMs+50 end
    function bridge:capabilities() return {registry=true,streets=true} end
    function bridge:telemetry() return {position=point(0),sessionMs=self.sessionMs} end
    function bridge:inventoryObservation() return {events={}} end
    function bridge:takeInspectionEvents() return {} end
    function bridge:endInspection() end
    function bridge:releaseInspectionBindings() end
    function bridge:rules() return {} end
    function bridge:isExplored() return true end
    function bridge:explorationGrid() return 1,"fixture-unit-grid" end
    function bridge:catalogJob() return done("local-catalog",{sourceId="local_game",signature="native-fixture",
        manifest={sourceClass="local",lineageId="game"},records=self.records,relations={}}) end
    function bridge:readModFile() return nil,"not_found" end
    local app=App.new(bridge,storage,{})
    return app,bridge
end
local function settle(app)
    for _=1,5000 do app:tick();if #app:view().diagnostics.jobs.queued==0 then return app:view() end end
    error("Fixture did not settle")
end
local function action(app,value)
    local ok,error=app:dispatch(value);assert(ok,error);return app:view()
end
local function finish(job)
    for _=1,10000 do local value=job.step(64);assert(not value.error,value.error);if value.done then return value.result end end
    error("Routing fixture did not finish")
end

local app=fixture();settle(app)
local sourceRoad={id="road:source",points={point(0),point(100)},width=5,properties={direction="both"}}
app.sources={{id="fixture_source",accessStatus="approved",enabled=true}}
app.packPartitions.fixture_source={sourceId="fixture_source",signature="source-v1",manifest={},roads={sourceRoad},records={}}
app.packRoads={sourceRoad};app.roads={sourceRoad};app.roadsById={[sourceRoad.id]=sourceRoad}
app.graph=finish(Routing.graphJob({sourceRoad},{}))
app.calculation={feasible=true};app.preview={status="ready"};app.execution={status="active"}
action(app,{type="setSource",sourceId="fixture_source",enabled=false})
equal(app.graph,nil,"A disabled source cannot remain routable before refresh publishes")
equal(#app.roads,0);equal(app.roadsById[sourceRoad.id],nil);equal(app.calculation,nil);equal(app.preview,nil)
equal(app.execution.status,"paused");equal(app.packPartitions.fixture_source,nil)
print("PASS public source disable immediately revokes a road graph and pauses execution without deleting source cache")
local app,bridge=fixture();settle(app)
action(app,{type="query",text='kind = place',scope={kind="entity",area={center=point(0),radius=20}}})
local near=settle(app)
equal(near.results.total,1);equal(near.results.rows[1].id,"place:near")
equal(near.effectiveQueryScope.area.center.mapId,"fixture-map");equal(near.effectiveQueryScope.floor,0)
action(app,{type="query",text='ALL(name = Near, name = Far) WITHIN area',scope={kind="area",area={center=point(0),radius=100}}})
equal(settle(app).results.total,1,"Both independently placed names share the explicit area")
action(app,{type="query",text='ALL(name = Near, name = Far) WITHIN area',scope={kind="area",area={center=point(0),radius=20}}})
equal(settle(app).results.total,0,"A distant member cannot satisfy the small nearby group")
action(app,{type="query",text='ALL(name = Near, name = Far) WITHIN area',scope={kind="area"}})
equal(settle(app).results.total,1);equal(app.queryScope.area.radius,100);equal(app.queryScope.area.center.x,0)
local previousScope=app.queryScope
for _,scope in ipairs({{kind="area",area={radius=-1}},{kind=false},{kind="area",area={center=false}},
    {kind="area",area={center={x=0,y=0,z=false}}},{kind="area",area={center={x=0/0,y=0,z=0},radius=10}},
    {kind="area",area={center={x=0,y=0,z=0,mapId="other-map"},radius=10}},{kind="invented"}}) do
    local ok,error=app:dispatch({type="query",text="Near",scope=scope});equal(ok,false);assert(error);equal(app.queryScope,previousScope)
end
print("PASS nearby queries use explicit bounded centers and radii and preserve current floor and map context")

action(app,{type="query",text='ALL(name = Near, name = Far) WITHIN area',scope={kind="area",area={center=point(0),radius=100}}});settle(app)
action(app,{type="saveQuery",name="Two places"})
local saved=app.searches[1];local savedText=Query.format(saved.ast)
equal(saved.scope.area.radius,100);equal(saved.scope.area.center.x,0);assert(saved.applicability)
action(app,{type="addWaypoint",name="Private churn",point=point(40)});settle(app)
action(app,{type="loadSavedQuery",id=saved.id});settle(app)
equal(app.savedQueryPreview,nil,"Private waypoints cannot cause an applicability warning")
equal(Query.format(app.queryAst),savedText);equal(app.results.total,1)
app:flush();settle(app)
local restored=App.new(bridge,app.storage,{});settle(restored)
action(restored,{type="loadSavedQuery",id=saved.id});settle(restored)
equal(restored.savedQueryPreview,nil);equal(restored.queryScope.area.radius,100);equal(Query.format(restored.queryAst),savedText)
restored.scope.rules="changed-rules"
action(restored,{type="query",text="Far",scope={kind="entity"}});settle(restored)
action(restored,{type="loadSavedQuery",id=saved.id})
assert(restored:view().savedQueryPreview.requiresConfirmation);equal(restored.queryText,"Far","Staging a warning cannot execute the saved query")
equal(restored.savedQueryPreview.text,savedText);equal(restored.savedQueryPreview.scope.area.radius,100)
action(restored,{type="cancelSavedQuery"});equal(restored.savedQueryPreview,nil);equal(restored.queryText,"Far")
action(restored,{type="loadSavedQuery",id=saved.id})
restored.scope.mods="changed-again"
local accepted=restored:dispatch({type="confirmSavedQuery",id=saved.id});equal(accepted,false);assert(restored.savedQueryPreview)
action(restored,{type="confirmSavedQuery",id=saved.id});settle(restored)
equal(restored.savedQueryPreview,nil);equal(Query.format(restored.queryAst),savedText);equal(restored.results.total,1)
print("PASS saved queries persist exact AST and nearby scope and require fresh confirmation when applicability changes")

restored.searches[#restored.searches+1]={id="legacy",name="Old query",text="Near",scope={kind="entity"}}
action(restored,{type="loadSavedQuery",id="legacy"});assert(restored.savedQueryPreview.requiresConfirmation)
assert(#restored.savedQueryPreview.warnings>0);action(restored,{type="cancelSavedQuery"})
local original=restored.searches[1]
restored.sources={{id="alpha",enabled=true,accessStatus="approved",availableDomains={"labels"},knownRegions={"north"},manifest={datasetVersion="v1",compatibility={maps={"fixture-map"}}}}}
restored.sourceConfig.alpha={enabled=true,regions={"north"}}
restored.settings["providers.enabled"]=true
action(restored,{type="saveQuery",name="Source scoped",text="Near",scope={kind="entity"}})
local sourceSaved=restored.searches[#restored.searches]
restored.sources[1].manifest.datasetVersion="v2"
action(restored,{type="loadSavedQuery",id=sourceSaved.id});equal(restored.savedQueryPreview,nil,"An ordinary dataset revision does not change applicability")
restored.sourceConfig.alpha.regions={"south"}
action(restored,{type="loadSavedQuery",id=sourceSaved.id});assert(restored.savedQueryPreview.requiresConfirmation)
assert(restored.savedQueryPreview.warnings[1]:find("sourcePolicy",1,true))
action(restored,{type="cancelSavedQuery"})
restored.sourceConfig.alpha.enabled=false
action(restored,{type="saveQuery",name="Disabled source",text="Near",scope={kind="entity"}})
local disabledSaved=restored.searches[#restored.searches]
restored.sourceConfig.alpha.regions={"elsewhere"};restored.sources[1].knownRegions={"elsewhere"}
action(restored,{type="loadSavedQuery",id=disabledSaved.id});equal(restored.savedQueryPreview,nil)
print("PASS legacy saved queries warn conservatively and active source policies warn without disabled-source or ordinary revision churn")
action(restored,{type="cancelSavedQuery"})
restored.scope.maps="changed-map";restored.scope.world="changed-world"
action(restored,{type="loadSavedQuery",id=original.id})
equal(restored.savedQueryPreview.originalScope.area.center.mapId,"fixture-map")
equal(restored.savedQueryPreview.scope.area.center.mapId,"changed-map")
equal(restored.savedQueryPreview.scope.area.center.x,0);assert(#restored.savedQueryPreview.warnings>=2)
action(restored,{type="confirmSavedQuery",id=original.id})
equal(restored.queryScope.area.center.mapId,"changed-map");equal(Query.format(restored.queryAst),savedText)
print("PASS saved nearby search explicitly previews world and map changes before coordinates are reused")
local erased,erasureBridge=fixture();settle(erased)
action(erased,{type="saveQuery",name="PRIVATE SEARCH NAME",text='name = "PRIVATE SEARCH EXPRESSION"',scope={kind="entity"}})
local erasedId=erased.searches[1].id
erased.scope.rules="changed-for-preview"
action(erased,{type="loadSavedQuery",id=erasedId});assert(erased.savedQueryPreview)
action(erased,{type="forgetProfile",confirm=true})
equal(erased.savedQueryPreview,nil);equal(erased._savedQueryStaging,nil)
for _,kind in ipairs({"confirmSavedQuery","cancelSavedQuery","loadSavedQuery"}) do
    equal(erased:dispatch({type=kind,id=erasedId}),false,"Saved query actions are fenced while erasure is pending")
end
equal(erased:loadSavedQuery(erasedId),false)
settle(erased);equal(#erased.searches,0);equal(erased.savedQueryPreview,nil);equal(erased._savedQueryStaging,nil)
equal(erased:dispatch({type="confirmSavedQuery",id=erasedId}),false)
local restarted=App.new(erasureBridge,erased.storage,{});settle(restarted)
equal(#restarted.searches,0);equal(restarted.savedQueryPreview,nil)
print("PASS forgetting a private profile clears saved query previews immediately and prevents stale confirmation after restart")

local app,bridge=fixture();settle(app)
function bridge:mapJob() return done("local-roads",{roads={sourceRoad},roadsById={[sourceRoad.id]=sourceRoad},spatial={cellSize=100,cells={}},coverage={state="fixture"}}) end
app:attachMap({width=100,height=100});settle(app)
action(app,{type="createPlan",targets={{id="low",point=point(10),approach=point(10)},{id="high",point=point(80),approach=point(80)}},origin={mode="fixed",point=point(0)},objective="shortest"});settle(app)
local lowId,highId=app.plan.stops[1].id,app.plan.stops[2].id
action(app,{type="editPlan",edit={type="updateStop",stopId=highId,changes={priority=100}}});settle(app)
equal(app.plan.stops[1].id,lowId,"Editing a priority cannot reorder a manual plan")
local planBefore=app.plan
local accepted=app:dispatch({type="editPlan",edit={type="updateStop",stopId=highId,changes={priority=101}}})
equal(accepted,false);equal(app.plan,planBefore)
action(app,{type="optimize"});settle(app)
equal(app.plan.stops[1].id,lowId);equal(app.preview.plan.stops[1].id,highId)
assert(app.preview.calculation.priorityPolicy);equal(app.preview.calculation.priorityScore,100)
action(app,{type="cancelPreview",previewId=app.preview.id});equal(app.plan.stops[1].id,lowId)
action(app,{type="optimize"});settle(app)
action(app,{type="applyPreview",previewId=app.preview.id});equal(app.plan.stops[1].id,highId)
action(app,{type="undo"});settle(app);equal(app.plan.stops[1].id,lowId)
print("PASS public stop priorities affect only explicit Optimize previews and retain cancel apply and undo")

local pending=fixture();settle(pending)
local ledger={id="fixture_source",accessStatus="approved",enabled=true,status="cached",
    effectiveFieldPrecedence={definition="fallback"},fieldPolicyOrigins={definition="source"}}
pending.sources={ledger};pending:publish()
action(pending,{type="setSource",sourceId="fixture_source",enabled=true,
    fieldPrecedence={definition="preferred"},regions={}})
local source=pending:view().sources[1]
assert(#pending:view().diagnostics.jobs.queued>0,"source checks have not settled")
equal(source.policyPending,true)
equal(source.configuredPolicy.fieldModes.definition,"preferred")
equal(source.configuredPolicy.fieldOrigins.definition,"field")
equal(source.configuredPolicy.fieldPrecedence.definition,2500)
assert(Json.isArray(source.configuredPolicy.config.regions));equal(#source.configuredPolicy.config.regions,0)
equal(source.effectiveFieldPrecedence.definition,"fallback","accepted preferences do not rewrite last validated ledger facts")
equal(ledger.effectiveFieldPrecedence.definition,"fallback")
action(pending,{type="setSource",sourceId="fixture_source",fieldPrecedence={},allRegions=true})
source=pending:view().sources[1]
equal(source.configuredPolicy.config.regions,nil)
equal(source.configuredPolicy.fieldOrigins.definition,"global")
equal(source.configuredPolicy.fieldModes.definition,"fallback")
equal(source.policyPending,true)
print("PASS pending source checks retain accepted configured preferences separately from last validated metadata")

local enabled=fixture();settle(enabled)
enabled.sources={{id="fixture_source",accessStatus="approved",enabled=false}}
action(enabled,{type="setSource",sourceId="fixture_source",enabled=true})
equal(enabled.prefs.world["providers.enabled"],true)
equal(enabled:view().settings.values["providers.enabled"],true)
equal(enabled:view().settings.origins["providers.enabled"],"world")
action(enabled,{type="setSetting",key="providers.enabled",scope="session",value=false})
action(enabled,{type="setSource",sourceId="fixture_source",enabled=true})
equal(enabled.prefs.world["providers.enabled"],true)
equal(enabled:view().settings.values["providers.enabled"],false,"a source preference cannot override an explicit session setting")
equal(enabled:view().settings.origins["providers.enabled"],"session")
print("PASS source opt-in preserves settings origins and the explicit higher session layer")

local original=app.plan
local originalCalculation=app.calculation
local originalUndo=#app.undoStack
for _,kind in ipairs({"createPlan","addToPlan"}) do
    for _,coordinate in ipairs({1e308,10000001}) do
        local accepted,reason=app:dispatch({type=kind,targets={{id="invalid-authored-point",point={x=coordinate,y=0,z=0,mapId="fixture-map"}}},origin={mode="current"}})
        equal(accepted,false);assert(reason)
        equal(app.plan,original,"a rejected itinerary cannot erase or replace the current draft")
        equal(app.calculation,originalCalculation)
        equal(#app.undoStack,originalUndo,"a rejected itinerary cannot add a misleading undo entry")
    end
end
print("PASS invalid authored route coordinates preserve the current draft calculation and undo history")
return "PASS policy workflows"
