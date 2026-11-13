local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

local Catalog=require "KnoxAtlas/Catalog"
local Candidates=require "KnoxAtlas/LocationCandidates"
local App = require "KnoxAtlas/App"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Json = require "KnoxAtlas/Json"
local Storage = require "KnoxAtlas/Storage"
local passed, failed = 0, 0

local function equal(actual, expected, reason)
    assert(actual == expected, (reason or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function test(name, run)
    local ok, failure = pcall(run)
    if ok then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(failure)) end
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end

local function point(x, y)
    return {x=x, y=y or 0, z=0, mapId="fixture-map"}
end

local function entity(id, name, x, evidence)
    return {id=id, kind=x and "place" or "item", name=name, properties={category="fixture"},
        claims={{id=id .. ":claim", sourceId="local_game", lineageId="fixture-native-data", evidence=evidence or "definition",
            applicability="matched", certainty=x and "static_location" or "definition_only", point=x and point(x) or nil}}}
end

local function defaultRecords()
    return {entity("place:depot", "Depot", 20, "placement"), entity("place:clinic", "Clinic", 80, "placement"),
        entity("item:Tool.Tool", "Tool definition", nil, "definition")}
end

local function completedJob(key, result, delay)
    local cancelled, remaining = false, delay or 0
    return {key=key, priority=5, signature=key,
        cancel=function() cancelled=true end,
        step=function()
            if cancelled then return {done=true, error="cancelled"} end
            if remaining > 0 then remaining=remaining-1; return {done=false, progress=0} end
            return {done=true, result=copy(result), progress=1}
        end}
end

local function fixtureIO()
    local fixture = {files={}}
    fixture.api = {
        read=function(path)
            if fixture.files[path] == nil then return nil, "not_found" end
            return fixture.files[path]
        end,
        write=function(path, text)
            assert(type(text) == "string", "storage boundary accepts text only")
            fixture.files[path]=text
            return true
        end,
        remove=function(path) fixture.files[path]=nil; return true end
    }
    return fixture
end

local function bridgeFixture(records, profile)
    local bridge = {mods={}, build="fixture-build", mapRevision=0, sessionMs=0, wallMs=100000,
        gameHours=10, records=copy(records or defaultRecords()), files={}, position=point(0), requestedProfiles={},
        identity={id=profile or "fixture-profile", world="fixture-world", generation="fixture-generation", character="fixture-character",
            maps="fixture-map", mods="fixture-mods", rules="fixture-rules", identityQuality="verified"}}
    function bridge:scope(requested)
        self.requestedProfiles[#self.requestedProfiles+1]=requested or "default"
        local result=copy(self.identity)
        if requested and requested~="default" then result.id=result.id .. ":" .. requested end
        return result
    end
    function bridge:clock() return {sessionMs=self.sessionMs, wallMs=self.wallMs, gameHours=self.gameHours} end
    function bridge:wallNow() return self.wallMs end
    function bridge:advance() self.sessionMs=self.sessionMs+50; self.wallMs=self.wallMs+50 end
    function bridge:capabilities() return {registry=true, streets=true} end
    function bridge:telemetry() return {position=copy(self.position), vehicle=copy(self.vehicle), sessionMs=self.sessionMs, gameHours=self.gameHours} end
    function bridge:inventoryObservation() return {events={}} end
    function bridge:takeInspectionEvents() return {} end
    function bridge:endInspection() end
    function bridge:releaseInspectionBindings() end
    function bridge:rules() return {} end
    function bridge:isExplored() return true end
    function bridge:explorationGrid() return 1,"fixture-unit-grid" end
    function bridge:readModFile(mod, path) return self.files[mod .. "/" .. path], self.files[mod .. "/" .. path] == nil and "not_found" or nil end
    function bridge:catalogJob()
        return completedJob("local-catalog", {sourceId="local_game", signature="native-" .. self.mapRevision,
            manifest={providerId="local_game", lineageId="fixture-native-data", sourceClass="local", enabled=true},
            records=copy(self.records), relations={}, coverage={state="fixture"}}, self.catalogDelay)
    end
    function bridge:mapJob()
        local road={id="road:main", name="Fixture road", sourceId="local_streets", mapSignature="fixture-map", width=10,
            points={point(0),point(100)}}
        return completedJob("local-roads", {roads={road}, roadsById={[road.id]=road},
            spatial={cellSize=100,cells={}}, coverage={state="fixture_street_geometry"}})
    end
    function bridge:shutdown() end
    return bridge
end

local function store(ioFixture, identity)
    local result, failure=Storage.new(ioFixture.api, identity)
    assert(result, tostring(failure))
    return result
end

local function settle(app)
    local started=app:view().clock.sessionMs
    for _=1,10000 do
        app:tick()
        local view=app:view()
        if view.clock.sessionMs>=started+200 and #view.diagnostics.jobs.queued == 0 then return view end
    end
    error("application did not settle within the fixture work limit")
end

local function action(app, value)
    local accepted, failure=app:dispatch(value)
    assert(accepted, value.type .. " was rejected: " .. tostring(failure))
    return app:view()
end

local detailRequest=0
local function preparedRow(app,id)
    detailRequest=detailRequest+1
    action(app,{type="prepareSelectionDetails",ids={id},requestId="workflow-details-"..detailRequest})
    settle(app)
    local details=app:view().selection.details
    equal(details.status,"ready");equal(details.preparedCount,1)
    return details.rows[1]
end

local function rejected(app, value)
    local accepted, failure=app:dispatch(value)
    equal(accepted, false, value.type .. " must reject the request")
    assert(type(failure)=="string" and #failure>0, "rejection must explain the failure")
    return failure
end

local function world(options)
    options=options or {}
    local ioFixture=options.io or fixtureIO()
    local bridge=options.bridge or bridgeFixture(options.records, options.profile)
    local storage=store(ioFixture, bridge:scope(options.global and options.global["privacy.profile"]))
    local app=App.new(bridge, storage, {global=options.global or {}, globalStore=options.globalStore,publicStore=options.publicStore})
    action(app,{type="searchVisibility",visible=true})
    settle(app)
    return {app=app, bridge=bridge, io=ioFixture, storage=storage}
end

local function withRoads(state)
    state.app:attachMap({width=100,height=100})
    settle(state.app)
    return state
end

local function createPlan(state, ids)
    action(state.app, {type="createPlan", ids=ids or {"place:depot", "place:clinic"}, origin={mode="current"}})
    local view=settle(state.app)
    assert(view.plan and view.plan.calculation and view.plan.calculation.feasible, "straight-road fixture route must calculate")
    return view.plan
end

local function findPlan(view, id)
    for _,plan in ipairs(view.library) do if plan.id==id then return plan end end
end

local function flush(state)
    state.app:flush()
    settle(state.app)
end

local function installPack(state, records, version)
    state.bridge.mods={"FixturePack"}
    state.bridge.files["FixturePack/media/knoxatlas/manifest.json"]=assert(Json.encode({schema=1, providerId="fixture_pack",
        lineageId="fixture-independent-snapshot", datasetVersion=version or "1", attribution="Synthetic workflow fixture",
        coordinateSpec={frame="pz-world-tiles"}, accessStatus="approved", license="Synthetic test data only",
        cache={retentionAllowed=true}, compatibility={builds={"fixture-build"}}, records=records}))
end

local function installSource(bridge, modId, providerId, records, relations)
    bridge.mods[#bridge.mods+1]=modId
    local path="media/knoxatlas/"..providerId..".json"
    bridge.files[modId.."/media/knoxatlas/manifest.json"]=assert(Json.encode({schema=1,providerId=providerId,
        lineageId="fictional:"..providerId,datasetVersion="fixture-1",attribution="Synthetic App workflow fixture",
        coordinateSpec={frame="pz-world-tiles"},accessStatus="approved",license="Synthetic test data only",
        cache={retentionAllowed=true},compatibility={builds={"fixture-build"},maps={"fixture-map"}},
        domains={"definitions","distributions","locations","labels"},segments={path}}))
    bridge.files[modId.."/"..path]=assert(Json.encode({records=records,relations=relations or Json.array()}))
end

local function source(view, id)
    for _,value in ipairs(view.sources) do if value.id==id then return value end end
    error("Installed fixture source is missing: "..id)
end

local function queued(view, key)
    for _,job in ipairs(view.diagnostics.jobs.queued) do if job.key==key then return true end end
    return false
end

local function visibleInspection(state, id, item)
    return {visible=true,scopeId=state.bridge.identity.id,locator={id=id,x=30,y=0,z=0,mapId="fixture-map",
        objectIndex=1,containerIndex=0,objectType="crate",sprite="fixture-crate",generation="one"},
        identityQuality="verified",origin="natural",containerKind="fixture",containerClass="crate",buildingId="fixture-building",
        gameHours=10,sessionMs=state.bridge.sessionMs+2000,inspectionStartedSessionMs=0,sessionId="fixture-session",
        inspectionId=id,sync="verified",settled=true,counts={[item]=1}}
end

test("Hidden Atlas waits for search demand and closing always cancels requested work",function()
    local io=fixtureIO();local bridge=bridgeFixture()
    local app=App.new(bridge,store(io,bridge:scope()),{})
    settle(app)
    assert(Catalog.resolve(app.catalog,"item:Tool.Tool") and app.lastValidResults==nil)
    equal(app.searchPending,false)
    action(app,{type="query",text="Tool definition"});settle(app)
    equal(app.results.total,1)
    action(app,{type="addWaypoint",name="Other",point=point(40)});settle(app)
    equal(app.results.catalogSignature,app.catalog.signature,"an explicitly requested query remains subscribed")
    action(app,{type="searchVisibility",visible=false})
    action(app,{type="addWaypoint",name="Tool definition depot",point=point(50)});settle(app)
    equal(app.results.total,1);assert(app.results.catalogSignature~=app.catalog.signature)
    equal(queued(app:view(),"search"),false)
    action(app,{type="searchVisibility",visible=true});settle(app)
    equal(app.results.total,2);equal(app.results.catalogSignature,app.catalog.signature)
    action(app,{type="query",text=""});assert(app.searchPending)
    app.erasingProfile=true
    action(app,{type="searchVisibility",visible=false})
    equal(app.searchPending,false);equal(queued(app:view(),"search"),false)
    equal(app.searchVisible,false);equal(app.searchRequested,false)
    app.erasingProfile=false
end)

test("Show on map displays only requested IDs without selecting or starting a trip", function()
    local state=world()
    action(state.app,{type="showSelection",ids={"place:clinic"}})
    local view=state.app:view()
    equal(view.selection.count,0); equal(view.plan,nil); equal(view.execution,nil)
    equal(#view.map.markers,1); equal(view.map.markers[1].id,"place:clinic")
    action(state.app,{type="select",ids={"place:depot"}})
    equal(state.app:view().map.markers[1].id,"place:clinic")
    equal(state.app:view().selection.entityIds[1],"place:depot")
end)

test("Explicit route IDs do not expand to the visual selection", function()
    local state=withRoads(world())
    action(state.app,{type="select",ids={"place:depot"}})
    createPlan(state,{"place:clinic"})
    local view=state.app:view()
    equal(#view.plan.stops,1); equal(view.plan.stops[1].targetId,"place:clinic")
    equal(view.selection.entityIds[1],"place:depot"); equal(view.execution,nil)
end)

test("Filtering retains checked IDs and reports hidden selections", function()
    local state=world()
    action(state.app,{type="select",ids={"place:depot","place:clinic"}})
    action(state.app,{type="query",text="Depot"}); settle(state.app)
    local view=state.app:view()
    equal(view.selection.count,2); equal(view.selection.hiddenCount,1)
    equal(view.selection.entityIds[1],"place:depot"); equal(view.selection.entityIds[2],"place:clinic")
    action(state.app,{type="select",ids={"place:depot"},selected=false})
    equal(state.app:view().selection.count,1); equal(state.app:view().selection.entityIds[1],"place:clinic")
end)

test("Select page and select all matching keep distinct counts and snapshots", function()
    local records={}
    for index=1,15 do records[index]=entity("place:site" .. index,"Site " .. index,index,"placement") end
    local state=world({records=records,global={["search.pageSize"]=10}})
    action(state.app,{type="query",text="kind = place"}); settle(state.app)
    action(state.app,{type="selectPage"}); settle(state.app)
    equal(state.app:view().selection.count,10)
    action(state.app,{type="selectAll"}); settle(state.app)
    local view=state.app:view()
    equal(view.selection.count,15); equal(view.selection.querySnapshot.matchedCount,15)
    assert(type(view.selection.querySnapshot.catalogSignature)=="string")
end)

test("Result pages keep full matching counts and off-page selection snapshot details",function()
    local records={}
    for index=1,15 do records[index]=entity(string.format("place:paged-%02d",index),"Paged "..index,index,"placement") end
    local state=world({records=records,global={["search.pageSize"]=10}})
    action(state.app,{type="query",text="kind = place"});settle(state.app)
    local result=state.app.results
    equal(result.total,15);equal(result.matchIds.count,15);equal(#result.rows,10)
    equal(result.page,1);equal(result.pageCount,2);equal(result.facets.kind.values.place,15)
    action(state.app,{type="selectAll"});settle(state.app)
    equal(state.app:view().selection.count,15)
    local snapshot=state.app.selectionSnapshot.catalogSignature
    action(state.app,{type="inspect",id="place:paged-15"});settle(state.app)
    equal(state.app.inspector.entity.locationCount,1)
    equal(state.app.inspector.entity.claims[1].id,"place:paged-15:claim")
    equal(state.app.inspector.entity.claims[1].point.x,15);assert(#state.app.inspector.matchedBy>0)
    action(state.app,{type="queryPage",page=2})
    equal(state.app:view().results.pagePending,true)
    rejected(state.app,{type="selectPage"})
    settle(state.app)
    equal(result.page,2);equal(#result.rows,5);equal(result.rows[1].id,"place:paged-11")
    equal(result.total,15);equal(result.facets.kind.values.place,15)
    equal(state.app.selectionSnapshot.catalogSignature,snapshot)
    action(state.app,{type="queryPage",page=1})
    action(state.app,{type="query",text="Paged 1"});settle(state.app)
    assert(state.app.results~=result);equal(state.app.results.page,1)
    equal(state.app:view().selection.count,15)
    equal(state.app.scheduler.failed,0)
end)

test("Refresh retains selected coordinates and evidence from the selection snapshot", function()
    local state=withRoads(world())
    action(state.app,{type="query",text="Depot"}); settle(state.app)
    action(state.app,{type="selectAll"}); settle(state.app)
    local signature=state.app:view().selection.querySnapshot.catalogSignature
    state.bridge.records={entity("place:depot","Moved depot",60,"possible_source"),entity("place:new","New place",90,"placement")}
    action(state.app,{type="rebuildLocal"}); settle(state.app)
    equal(state.app:view().selection.querySnapshot.catalogSignature,signature)
    equal(state.app:view().selection.count,1)
    action(state.app,{type="inspect",id="place:depot"})
    local selected=state.app:view().inspector.entity
    equal(selected.name,"Depot"); equal(selected.claims[1].point.x,20); equal(selected.claims[1].evidence,"placement")
    createPlan(state,{"place:depot"})
    equal(state.app:view().plan.stops[1].target.x,20)
end)

test("Inspecting a matching row retains its explanation without checking it", function()
    local state=world()
    action(state.app,{type="query",text="Depot"}); settle(state.app)
    local row=state.app:view().results.rows[1]
    assert(row.matchedBy and row.evidence, "query rows must expose their evidence")
    action(state.app,{type="inspect",id=row.id,matchedBy=row.matchedBy,evidence=row.evidence})
    local view=state.app:view()
    equal(view.inspector.entity.id,"place:depot"); equal(view.selection.count,0); equal(view.plan,nil)
    equal(assert(Json.encode(view.inspector.matchedBy)),assert(Json.encode(row.matchedBy)))
    equal(assert(Json.encode(view.inspector.evidence)),assert(Json.encode(Candidates.evidence(row.evidence))))
end)

test("Selection order becomes route order and the stop cap rejects atomically", function()
    local state=withRoads(world({records={entity("place:a","A",20,"placement"),entity("place:b","B",50,"placement"),entity("place:c","C",80,"placement")},global={["route.maxStops"]=2}}))
    action(state.app,{type="select",ids={"place:b","place:a"}})
    action(state.app,{type="createPlan",origin={mode="current"}}); settle(state.app)
    local plan=state.app:view().plan
    equal(plan.stops[1].targetId,"place:b"); equal(plan.stops[2].targetId,"place:a")
    rejected(state.app,{type="addToPlan",ids={"place:c"}})
    equal(#state.app:view().plan.stops,2); equal(state.app:view().plan.revision,plan.revision)
end)

test("An unlocated item definition cannot become a route or private pin", function()
    local state=withRoads(world())
    action(state.app,{type="select",ids={"item:Tool.Tool"}})
    rejected(state.app,{type="createPlan"}); rejected(state.app,{type="pinSelection"})
    equal(state.app:view().plan,nil); equal(#state.app:view().map.markers,0)
    action(state.app,{type="inspect",id="item:Tool.Tool"})
    equal(state.app:view().inspector.entity.kind,"item")
end)

test("Waypoint create edit restart and delete preserve one private identity", function()
    local state=world()
    action(state.app,{type="addWaypoint",name="Camp",point=point(35),tags={"supply"},note="Private camp"}); settle(state.app)
    action(state.app,{type="query",text="Camp"}); settle(state.app)
    local id=state.app:view().results.rows[1].id
    assert(id:find("waypoint:",1,true)==1)
    action(state.app,{type="editWaypoint",id=id,name="Camp north",point=point(40),tags={"home"},note="Moved camp"}); settle(state.app)
    action(state.app,{type="select",ids={id}})
    action(state.app,{type="batchTag",tags={"home"}})
    action(state.app,{type="pinSelection"}); settle(state.app)
    flush(state)
    local restored=world({io=state.io})
    action(restored.app,{type="query",text="Camp"}); settle(restored.app)
    equal(restored.app:view().results.total,1); equal(restored.app:view().results.rows[1].id,id)
    action(restored.app,{type="inspect",id=id})
    local value=restored.app:view().inspector.entity
    equal(value.name,"Camp north"); equal(value.claims[1].point.x,40); equal(value.properties.tags[1],"home")
    action(restored.app,{type="deleteWaypoint",id=id}); settle(restored.app); flush(restored)
    local deleted=world({io=state.io})
    action(deleted.app,{type="query",text="Camp"}); settle(deleted.app)
    equal(deleted.app:view().results.total,0)
end)

test("Tags and pins annotate the canonical entity without creating a waypoint", function()
    local state=world()
    action(state.app,{type="select",ids={"place:depot"}})
    action(state.app,{type="batchTag",tags={"supply"}}); action(state.app,{type="pinSelection"}); settle(state.app)
    action(state.app,{type="query",text="id = place:depot"}); settle(state.app)
    equal(state.app:view().results.total,1); equal(#state.app:view().map.markers,1)
    equal(state.app:view().map.markers[1].id,"place:depot")
    action(state.app,{type="export",kind="waypoints"})
    equal(#assert(Json.decode(state.app:view().exportText)).records,0)
    flush(state)
    local restored=world({io=state.io})
    action(restored.app,{type="inspect",id="place:depot"})
    local value=restored.app:view().inspector.entity
    equal(value.kind,"place"); equal(value.properties.tags[1],"supply"); equal(value.properties.pinned,true)
    equal(#restored.app:view().map.markers,1); equal(restored.app:view().map.markers[1].id,"place:depot")
end)

test("Save and Save as keep independent named intent while autosave recovers a draft", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Supply run"}); settle(state.app)
    local savedId=state.app:view().plan.id
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[1].id,changes={label="Draft label"}}}); settle(state.app)
    action(state.app,{type="savePlanAs",name="Alternate run"}); settle(state.app)
    local alternateId=state.app:view().plan.id
    assert(alternateId~=savedId); equal(#state.app:view().library,2)
    equal(findPlan(state.app:view(),savedId).stops[1].label,"Depot")
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[1].id,changes={label="Unfinished draft"}}}); settle(state.app)
    flush(state)
    local restored=withRoads(world({io=state.io}))
    equal(restored.app:view().plan.id,alternateId); equal(restored.app:view().plan.stops[1].label,"Unfinished draft")
    equal(restored.app:view().plan.dirty,true,"Recovering a working edit preserves replacement protection")
    rejected(restored.app,{type="loadPlan",planId=savedId})
    equal(findPlan(restored.app:view(),alternateId).stops[1].label,"Draft label")
    equal(findPlan(restored.app:view(),savedId).name,"Supply run"); equal(restored.app:view().execution,nil)
end)

test("Load protects an unsaved draft and previews before an explicit Apply", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Supply run"}); settle(state.app)
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[1].id,changes={label="Unsaved stop"}}}); settle(state.app)
    rejected(state.app,{type="loadPlan",planId=plan.id})
    equal(state.app:view().plan.stops[1].label,"Unsaved stop")
    action(state.app,{type="loadPlan",planId=plan.id,discardDraft=true})
    local view=state.app:view()
    equal(view.plan.stops[1].label,"Unsaved stop"); equal(view.preview.plan.stops[1].label,"Depot"); equal(view.execution,nil)
    action(state.app,{type="cancelPreview"}); equal(state.app:view().plan.stops[1].label,"Unsaved stop")
    action(state.app,{type="loadPlan",planId=plan.id,discardDraft=true}); settle(state.app)
    action(state.app,{type="applyPreview",previewId=state.app:view().preview.id}); settle(state.app)
    equal(state.app:view().plan.stops[1].label,"Depot"); equal(state.app:view().execution,nil)
end)

test("Load can retain saved preferences or explicitly apply current defaults", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Saved settings"}); settle(state.app)
    action(state.app,{type="setSetting",key="route.objective",value="balanced",scope="session"})
    action(state.app,{type="loadPlan",planId=plan.id,settings="saved"})
    equal(state.app:view().preview.plan.settings["route.objective"],"shortest")
    equal(state.app:view().preview.plan.settings.objective,"shortest")
    action(state.app,{type="cancelPreview"})
    action(state.app,{type="loadPlan",planId=plan.id,settings="current"})
    equal(state.app:view().preview.plan.settings["route.objective"],"balanced")
    equal(state.app:view().preview.plan.settings.objective,"balanced")
end)

test("Explicit saved versus draft exports cannot silently exchange their targets", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Supply run"}); settle(state.app)
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[1].id,changes={label="Draft only"}}}); settle(state.app)
    action(state.app,{type="export",kind="plan",id=plan.id,target="saved"})
    equal(assert(Json.decode(state.app:view().exportText)).plan.stops[1].label,"Depot")
    action(state.app,{type="export",kind="plan",id=plan.id,target="draft"})
    equal(assert(Json.decode(state.app:view().exportText)).plan.stops[1].label,"Draft only")
end)

test("The configured current-settings load default governs the preview", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Saved defaults"}); settle(state.app)
    action(state.app,{type="setSetting",key="route.objective",value="balanced",scope="session"})
    action(state.app,{type="setSetting",key="library.loadSettings",value="current",scope="session"})
    action(state.app,{type="loadPlan",planId=plan.id})
    equal(state.app:view().preview.plan.settings["route.objective"],"balanced")
    equal(state.app:view().preview.plan.settings.objective,"balanced")
    equal(state.app:view().plan.settings.objective,"shortest")
end)

test("Library metadata and duplication leave current draft intent intact", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Supply run"}); settle(state.app)
    action(state.app,{type="renamePlan",planId=plan.id,name="Weekly run"})
    action(state.app,{type="setPlanMetadata",planId=plan.id,tags={"supply"},notes="Stored notes",favorite=true})
    action(state.app,{type="duplicatePlan",planId=plan.id})
    local view=state.app:view()
    equal(#view.library,2); equal(view.plan.name,"Supply run")
    local saved=findPlan(view,plan.id)
    equal(saved.name,"Weekly run"); equal(saved.tags[1],"supply"); equal(saved.favorite,true)
    local duplicate=view.library[2]
    assert(duplicate.id~=plan.id); equal(duplicate.stops[1].id,plan.stops[1].id)
    equal(duplicate.name,"Weekly run copy")
end)

test("A plan import validates stages and cancels without replacing the draft", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="export",kind="plan",target="draft",includeExecution=true})
    local text=state.app:view().exportText
    rejected(state.app,{type="import",kind="plan",apply=true})
    rejected(state.app,{type="import",kind="plan",text="{broken"})
    equal(state.app:view().plan.id,plan.id)
    action(state.app,{type="import",kind="plan",text=text})
    equal(state.app:view().plan.id,plan.id); assert(state.app:view().importPreview)
    action(state.app,{type="import",kind="plan",cancel=true})
    equal(state.app:view().importPreview,nil); equal(state.app:view().plan.id,plan.id)
    action(state.app,{type="import",kind="plan",text=text})
    action(state.app,{type="import",kind="plan",apply=true}); settle(state.app)
    action(state.app,{type="applyPreview",previewId=state.app.preview.id})
    assert(state.app:view().plan.id~=plan.id); equal(#state.app:view().plan.stops,2); equal(state.app:view().execution,nil)
end)

test("Future schema and invalid settings imports cannot mutate current state", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    rejected(state.app,{type="import",kind="plan",text='{"schema":2,"kind":"plan"}'})
    equal(state.app:view().importPreview,nil); equal(state.app:view().plan.id,plan.id)
    rejected(state.app,{type="import",kind="settings",text='{"schema":1,"values":{"route.maxStops":0}}'})
    equal(state.app:view().settings.values["route.maxStops"],100); equal(state.app:view().plan.id,plan.id)
end)

test("Malformed waypoint batches reject every row before changing private data or the draft",function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="addWaypoint",name="Original camp",point=point(35)})
    local original=assert(Json.encode(state.app:view().waypoints))
    local valid={id="waypoint:foreign",name="Imported camp",point=point(50),note="A note",tags={"supply"},collection="Camps",visible=true}
    local invalid={7,Json.null,Json.array(),{name="Missing coordinates"}}
    for _,change in ipairs({{id=7},{name=false},{name=string.rep("n",257)},{note=7},{note=string.rep("n",4097)},
        {collection={}},{collection=string.rep("f",257)},{visible="yes"},{tags="supply"},{tags={supply=true}},
        {tags={"valid",false}},{tags={string.rep("t",257)}},{point={x=50,y=0}},{point={x=50,y=0,z=0.5}},
        {point={x=50,y=0,z=-33}},{point={x=50,y=0,z=65}},{point={x=10000001,y=0,z=0}},
        {point={x=50,y=-10000001,z=0}},{point={x=50,y=0,z=0,mapId=7}},
        {point={x=50,y=0,z=0,mapId="other-map"}}}) do
        local row=copy(valid); row.id="waypoint:invalid"
        for key,value in pairs(change) do row[key]=value end
        invalid[#invalid+1]=row
    end
    local tooManyTags=copy(valid); tooManyTags.id="waypoint:too-many-tags"; tooManyTags.tags={}
    for _=1,65 do tooManyTags.tags[#tooManyTags.tags+1]="supply" end
    invalid[#invalid+1]=tooManyTags
    for _,row in ipairs(invalid) do
        rejected(state.app,{type="import",kind="waypoints",text=assert(Json.encode({schema=1,kind="waypoints",records=Json.array({valid,row})}))})
        equal(assert(Json.encode(state.app:view().waypoints)),original,"A failed batch preserves every waypoint")
        equal(state.app:view().plan.id,plan.id); equal(state.app:view().importPreview,nil)
    end
    for _,text in ipairs({'{"schema":1,"records":{"1":{}}}',
        '{"schema":1,"kind":"settings","records":[]}','{"schema":1,"records":[{"name":"Infinity","point":{"x":1e309,"y":0,"z":0}}]}',
        'os.execute("untrusted input")'}) do
        rejected(state.app,{type="import",kind="waypoints",text=text})
    end
    rejected(state.app,{type="import",kind="waypoints",text=assert(Json.encode({schema=1,records={valid,valid}}))})
    equal(assert(Json.encode(state.app:view().waypoints)),original); equal(state.app:view().plan.id,plan.id)
    action(state.app,{type="query",text="Original camp"}); settle(state.app)
    equal(state.app:view().results.total,1); equal(state.app.scheduler.failed,0)
end)

test("Waypoint import previews isolate validated data and activate fresh private claims only on apply",function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="addWaypoint",name="Existing camp",point=point(35)})
    local existingId=state.app:view().waypoints[1].id
    local row={id="waypoint:foreign",kind="container",name="Imported camp",note="Keep this note",tags={"supply"},
        collection="Personal camps",visible=false,point={x=50,y=25,z=-32,mapId="fixture-map"},scope={id="foreign-profile"},
        properties={memoryId="foreign-memory",state="empty"},execution={status="active"},
        claims={{id="foreign-claim",sourceId="local_game",lineageId="foreign-profile",evidence="observation",point=point(90)}}}
    local text=assert(Json.encode({schema=1,kind="waypoints",records={row}}))
    action(state.app,{type="import",kind="waypoints",text=text})
    equal(#state.app:view().waypoints,1); equal(state.app:view().plan.id,plan.id)
    action(state.app,{type="import",cancel=true})
    rejected(state.app,{type="import",kind="waypoints",apply=true})
    equal(#state.app:view().waypoints,1); equal(state.app:view().plan.id,plan.id)
    action(state.app,{type="import",kind="waypoints",text=text})
    local preview=state.app:view().importPreview
    preview.value={records={false}}
    action(state.app,{type="import",kind="waypoints",apply=true}); settle(state.app)
    equal(#state.app:view().waypoints,2); equal(state.app:view().plan.id,plan.id)
    local imported=state.app:view().waypoints[2]
    assert(imported.id~=row.id and imported.id~=existingId and imported.id:find("waypoint:",1,true)==1)
    equal(imported.kind,"waypoint"); equal(imported.name,"Imported camp"); equal(imported.note,"Keep this note")
    equal(imported.tags[1],"supply"); equal(imported.collection,"Personal camps"); equal(imported.visible,false)
    equal(imported.point.x,50); equal(imported.point.y,25); equal(imported.point.z,-32); equal(imported.point.mapId,"fixture-map")
    equal(#imported.claims,1); equal(imported.claims[1].id,imported.id..":annotation")
    equal(imported.claims[1].sourceId,"knoxatlas:private"); equal(imported.claims[1].lineageId,state.app.scope.id)
    equal(imported.claims[1].evidence,"annotation"); equal(imported.claims[1].certainty,"user_annotation")
    equal(imported.claims[1].point.x,50); equal(imported.claims[1].point.z,-32)
    equal(imported.properties.memoryId,nil); equal(imported.scope,nil); equal(imported.execution,nil)
    rejected(state.app,{type="import",kind="waypoints",apply=true})
    flush(state)
    local restored=world({io=state.io})
    equal(#restored.app:view().waypoints,2)
    equal(restored.app:view().waypoints[2].id,imported.id); equal(restored.app:view().waypoints[2].claims[1].id,imported.id..":annotation")
    action(restored.app,{type="query",text="Imported camp"}); settle(restored.app)
    equal(restored.app:view().results.total,1); equal(restored.app.scheduler.failed,0)
end)

test("Legacy empty waypoint lists and tags import with fresh identities after restart",function()
    local state=world()
    action(state.app,{type="import",kind="waypoints",text='{"schema":1,"records":{}}'})
    action(state.app,{type="import",kind="waypoints",apply=true})
    equal(#state.app:view().waypoints,0)
    local text='{"schema":1,"records":[{"name":"Legacy camp","point":{"x":50,"y":0,"z":64},"tags":{}}]}'
    action(state.app,{type="import",kind="waypoints",text=text})
    action(state.app,{type="import",kind="waypoints",apply=true})
    local first=state.app:view().waypoints[1]
    equal(#first.tags,0); equal(first.point.z,64)
    flush(state)
    local restored=world({io=state.io})
    action(restored.app,{type="import",kind="waypoints",text=text})
    action(restored.app,{type="import",kind="waypoints",apply=true}); settle(restored.app)
    local second=restored.app:view().waypoints[2]
    assert(second.id~=first.id and second.claims[1].id~=first.claims[1].id,"A later import cannot reuse a saved identity")
    equal(second.claims[1].lineageId,restored.app.scope.id)
    action(restored.app,{type="export",kind="waypoints"})
    local exported=assert(Json.decode(restored.app:view().exportText))
    assert(Json.isArray(exported.records[2].tags),"A normalized legacy tag list exports as an array")
end)

test("Empty waypoint exports round trip and combined capacity is checked again at apply",function()
    local state=world()
    action(state.app,{type="export",kind="waypoints"})
    local text=state.app:view().exportText
    assert(Json.isArray(assert(Json.decode(text)).records),"An empty waypoint export remains a list")
    action(state.app,{type="import",kind="waypoints",text=text})
    action(state.app,{type="import",kind="waypoints",apply=true})
    equal(#state.app:view().waypoints,0)
    local row={name="Capacity camp",point=point(50)}
    local records=Json.array()
    for _=1,10001 do records[#records+1]=row end
    action(state.app,{type="import",kind="waypoints",text=assert(Json.encode({schema=1,records=records}))})
    settle(state.app); equal(state.app.importPreview.status,"error")
    equal(#state.app:view().waypoints,0)
    table.remove(records); table.remove(records)
    action(state.app,{type="import",kind="waypoints",text=assert(Json.encode({schema=1,records=records}))})
    settle(state.app); equal(state.app.importPreview.status,"ready")
    action(state.app,{type="import",kind="waypoints",apply=true})
    settle(state.app); equal(#state.app:view().waypoints,9999)
    action(state.app,{type="import",kind="waypoints",text=assert(Json.encode({schema=1,records={row}}))})
    action(state.app,{type="addWaypoint",name="Last available camp",point=point(55)})
    local original=state.app:view().waypoints
    rejected(state.app,{type="import",kind="waypoints",apply=true})
    equal(state.app:view().waypoints,original); equal(#state.app:view().waypoints,10000)
    rejected(state.app,{type="addWaypoint",name="Beyond capacity",point=point(60)})
    equal(state.app:view().waypoints,original); equal(#state.app:view().waypoints,10000)
    action(state.app,{type="import",cancel=true})
    state.app:shutdown()
end)

test("Settings and private waypoint exports honor the profile redaction choice",function()
    local state=world({global={["privacy.profile"]="private-profile-name"}})
    action(state.app,{type="addWaypoint",name="Private camp",point=point(50)})
    action(state.app,{type="export",kind="settings"})
    local redacted=assert(Json.decode(state.app:view().exportText))
    equal(redacted.values["privacy.profile"],nil); equal(redacted.values["route.maxStops"],100)
    action(state.app,{type="export",kind="settings",redaction={profile=false}})
    equal(assert(Json.decode(state.app:view().exportText)).values["privacy.profile"],"private-profile-name")
    action(state.app,{type="export",kind="waypoints"})
    equal(assert(Json.decode(state.app:view().exportText)).records[1].claims[1].lineageId,nil)
    action(state.app,{type="export",kind="waypoints",redaction={profile=false}})
    equal(assert(Json.decode(state.app:view().exportText)).records[1].claims[1].lineageId,state.app.scope.id)
end)

test("Trip restart resumes persisted progress while a new trip resets only execution", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Reusable run"}); settle(state.app)
    action(state.app,{type="startTrip",mode="new"})
    local executionId=state.app:view().execution.id
    action(state.app,{type="skipStop",stopId=plan.stops[1].id})
    action(state.app,{type="completeObjective",stopId=plan.stops[1].id})
    action(state.app,{type="pauseTrip"}); flush(state)
    local restored=withRoads(world({io=state.io}))
    equal(restored.app:view().execution.status,"paused"); equal(restored.app:view().execution.id,executionId)
    action(restored.app,{type="resumeTrip"})
    assert(restored.app:view().execution.skipped[plan.stops[1].id]); assert(restored.app:view().execution.objectives[plan.stops[1].id])
    action(restored.app,{type="startTrip",mode="new"})
    local view=settle(restored.app)
    assert(view.execution.id~=executionId); equal(view.execution.skipped[plan.stops[1].id],nil); equal(view.execution.objectives[plan.stops[1].id],nil)
    equal(findPlan(view,plan.id).stops[1].targetId,"place:depot"); equal(#view.plan.stops,2)
end)

test("Finished trips restore terminal status and exact arrival and objective progress",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app)
    for x=1,80 do state.bridge.position=point(x); state.app:tick() end
    for _=1,20 do state.app:tick() end
    local execution=state.app:view().execution
    equal(execution.status,"finished","Navigation finishes after both arrivals"); equal(execution.currentStopId,nil)
    for _,stop in ipairs(plan.stops) do
        equal(execution.reached[stop.id].kind,"arrival"); equal(execution.reached[stop.id].objectiveComplete,false)
    end
    for id in pairs(execution.objectives) do error("Arrival must not confirm objective "..id) end
    action(state.app,{type="completeObjective",stopId=plan.stops[1].id}); flush(state)
    local saved=assert(state.storage:load("execution"))
    equal(saved.execution.status,"finished"); equal(saved.execution.objectives[plan.stops[1].id].confirmed,true)
    equal(saved.execution.objectives[plan.stops[2].id],nil)
    for _,status in ipairs({"finished","complete"}) do
        if status=="complete" then
            saved.execution.status=status
            local job=assert(state.storage:saveJob("execution",saved)); local done
            for _=1,10000 do
                local result=job.step(128)
                if result.done then assert(not result.error,result.error); done=true; break end
            end
            assert(done,"The supported terminal status must reach public storage")
        end
        local restored=world({io=state.io}); local view=restored.app:view()
        equal(view.execution.status,"finished","A cold route preview retains the saved terminal state")
        withRoads(restored); view=restored.app:view()
        equal(view.execution.status,"finished"); equal(view.guidance.status,"finished"); equal(view.guidance.warning,"Trip finished.")
        local expected=copy(saved.execution); expected.status="finished"
        equal(assert(Json.encode(view.execution)),assert(Json.encode(expected)),"Restoration retains progress and normalizes the supported terminal alias")
        equal(restored.app.pendingTrip,nil)
    end
end)

test("Active trips restore paused with exact progress until explicit Resume",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app)
    action(state.app,{type="skipStop",stopId=plan.stops[1].id})
    action(state.app,{type="completeObjective",stopId=plan.stops[1].id}); settle(state.app); flush(state)
    local saved=assert(state.storage:load("execution")).execution
    equal(saved.status,"active"); equal(saved.currentStopId,plan.stops[2].id)
    local bridge=bridgeFixture(); bridge.position=point(60)
    local restored=withRoads(world({io=state.io,bridge=bridge})); local view=restored.app:view()
    equal(view.execution.status,"paused"); equal(view.guidance.status,"paused")
    equal(view.guidance.warning,"Guidance paused. Resume after reviewing the route.")
    saved.status="paused"
    equal(assert(Json.encode(view.execution)),assert(Json.encode(saved)),"Restoration changes only the active status")
    equal(restored.app.pendingTrip,nil)
    action(restored.app,{type="resumeTrip"}); settle(restored.app)
    equal(restored.app.execution.status,"active"); equal(restored.app.execution.id,saved.id)
    equal(restored.app.execution.currentStopId,plan.stops[2].id)
    equal(restored.app.calculation.resolvedOrigin.x,60); equal(restored.app.calculation.distanceTiles,20)
    equal(assert(Json.encode(restored.app.execution.skipped)),assert(Json.encode(saved.skipped)))
    equal(assert(Json.encode(restored.app.execution.objectives)),assert(Json.encode(saved.objectives)))
end)

test("Restored paused missing and unknown statuses retain the safe paused fallback",function()
    local state=withRoads(world()); createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app); flush(state)
    local saved=assert(state.storage:load("execution"))
    for _,case in ipairs({{status="paused"},{},{status="unknown"}}) do
        saved.execution.status=case.status
        local job=assert(state.storage:saveJob("execution",saved)); local done
        for _=1,10000 do
            local result=job.step(128)
            if result.done then assert(not result.error,result.error); done=true; break end
        end
        assert(done,"The existing status input must reach public storage")
        local restored=withRoads(world({io=state.io})); local view=restored.app:view()
        equal(view.execution.status,"paused"); equal(view.execution.id,saved.execution.id)
        equal(view.guidance.status,"paused"); equal(restored.app.pendingTrip,nil)
    end
end)

test("Start from a selected stop is explicit and does not rewrite the saved plan", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Reusable run"}); settle(state.app)
    action(state.app,{type="startTrip",mode="selected",stopId=plan.stops[2].id})
    local view=state.app:view()
    equal(view.execution.currentStopId,plan.stops[2].id); equal(#view.plan.stops,2)
    equal(#findPlan(view,plan.id).stops,2); equal(view.execution.objectives[plan.stops[1].id],nil)
end)

test("Source enable disable and public purge preserve private records and named plans", function()
    local state=withRoads(world())
    action(state.app,{type="addWaypoint",name="Private camp",point=point(45)}); settle(state.app)
    local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Private run"}); settle(state.app)
    installPack(state,{entity("place:pack","Pack location",70,"annotation")})
    action(state.app,{type="refreshSources"}); settle(state.app)
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=true}); settle(state.app)
    action(state.app,{type="query",text="Pack location"}); settle(state.app)
    equal(state.app:view().results.total,1)
    installPack(state,{entity("place:pack","Superseded pack location",90,"annotation")},"2")
    action(state.app,{type="refreshSources"})
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=false}); settle(state.app)
    action(state.app,{type="purgePublic"}); settle(state.app)
    action(state.app,{type="query",text="Pack location"}); settle(state.app)
    equal(state.app:view().results.total,0)
    action(state.app,{type="query",text="Private camp"}); settle(state.app)
    equal(state.app:view().results.total,1); equal(findPlan(state.app:view(),plan.id).name,"Private run")
    flush(state)
    local restored=world({io=state.io})
    equal(#restored.app:view().map.markers,1); equal(findPlan(restored.app:view(),plan.id).name,"Private run")
end)

test("Layered settings reset to the lower layer and persist only the requested scopes", function()
    local ioFixture=fixtureIO()
    local globalStore=store(ioFixture,{id="fixture-global",world="global",generation="one",character="global"})
    local state=world({io=ioFixture,globalStore=globalStore})
    action(state.app,{type="setSetting",key="map.opacity",value=0.4,scope="global"})
    action(state.app,{type="setSetting",key="map.opacity",value=0.6,scope="world"})
    action(state.app,{type="setSetting",key="map.opacity",value=0.8,scope="session"})
    equal(state.app:view().settings.values["map.opacity"],0.8); equal(state.app:view().settings.origins["map.opacity"],"session")
    action(state.app,{type="resetSetting",key="map.opacity",scope="session"})
    equal(state.app:view().settings.values["map.opacity"],0.6); equal(state.app:view().settings.origins["map.opacity"],"world")
    flush(state)
    local global=globalStore:load("settings")
    assert(global,"global settings must persist")
    equal(global.values["map.opacity"],0.4)
    local restored=world({io=ioFixture,global=global.values,globalStore=globalStore})
    equal(restored.app:view().settings.values["map.opacity"],0.6)
    action(restored.app,{type="resetSetting",key="map.opacity",scope="world"})
    equal(restored.app:view().settings.values["map.opacity"],0.4); equal(restored.app:view().settings.origins["map.opacity"],"global")
    action(restored.app,{type="resetSetting",key="map.opacity",scope="global"}); settle(restored.app)
    equal(restored.app:view().settings.values["map.opacity"],0.9); equal(restored.app:view().settings.origins["map.opacity"],"default")
end)

test("Private profile namespaces isolate waypoints and preferences", function()
    local state=world()
    action(state.app,{type="addWaypoint",name="First profile camp",point=point(45)}); settle(state.app)
    action(state.app,{type="setSetting",key="map.opacity",value=0.4,scope="world"}); flush(state)
    local other=world({io=state.io,profile="other-profile"})
    action(other.app,{type="query",text="First profile camp"}); settle(other.app)
    equal(other.app:view().results.total,0); equal(other.app:view().settings.values["map.opacity"],0.9)
    local restored=world({io=state.io})
    action(restored.app,{type="query",text="First profile camp"}); settle(restored.app)
    equal(restored.app:view().results.total,1); equal(restored.app:view().settings.values["map.opacity"],0.4)
end)

test("Undo and redo restore route order without modifying the named save", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Original order"}); settle(state.app)
    action(state.app,{type="editPlan",edit={type="moveStop",stopId=plan.stops[1].id,index=2}}); settle(state.app)
    equal(state.app:view().plan.stops[1].targetId,"place:clinic")
    action(state.app,{type="undo"}); settle(state.app)
    equal(state.app:view().plan.stops[1].targetId,"place:depot")
    action(state.app,{type="redo"}); settle(state.app)
    equal(state.app:view().plan.stops[1].targetId,"place:clinic")
    equal(findPlan(state.app:view(),plan.id).stops[1].targetId,"place:depot")
end)

test("An intervening route edit makes an earlier preview inapplicable", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="previewEdit",edit={type="updateStop",stopId=plan.stops[1].id,changes={label="Stale preview"}}})
    local previewId=state.app:view().preview.id
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[1].id,changes={label="Current edit"}}}); settle(state.app)
    rejected(state.app,{type="applyPreview",previewId=previewId})
    equal(state.app:view().plan.stops[1].label,"Current edit"); equal(state.app:view().preview,nil)
end)

test("A newer query supersedes pending results and invalid input preserves valid rows", function()
    local state=world()
    action(state.app,{type="query",text="Depot"})
    action(state.app,{type="query",text="Clinic"}); settle(state.app)
    local view=state.app:view()
    equal(view.results.total,1); equal(view.results.rows[1].id,"place:clinic")
    rejected(state.app,{type="query",text="kind ="})
    equal(state.app:view().results.rows[1].id,"place:clinic"); assert(state.app:view().results.error)
end)

test("A pending select all job cannot undo a newer checkbox action", function()
    local state=world()
    action(state.app,{type="query",text="kind = place OR kind = item"}); settle(state.app)
    action(state.app,{type="selectAll"})
    action(state.app,{type="select",ids={"place:depot"},selected=false}); settle(state.app)
    local view=state.app:view()
    equal(view.selection.count,2,"clearing one ID retains the other matching selections")
    for _,id in ipairs(view.selection.entityIds) do assert(id~="place:depot","a stale selection must not check an explicitly cleared ID") end
end)

test("A vehicle change prevents applying a preview calculated for the previous vehicle", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="previewEdit",edit={type="updateStop",stopId=plan.stops[1].id,changes={label="Old vehicle preview"}}})
    local previewId=state.app:view().preview.id
    state.bridge.vehicle={id="fixture-wide-vehicle",minWidth=20}
    settle(state.app)
    rejected(state.app,{type="applyPreview",previewId=previewId})
    equal(state.app:view().plan.stops[1].label,"Depot")
end)

test("General searches remain independent of valid or infeasible draft corridors", function()
    local state=withRoads(world())
    action(state.app,{type="addWaypoint",name="Far annotation",point={x=600,y=600,z=0}})
    settle(state.app)
    local plan=createPlan(state)
    action(state.app,{type="query",text="kind = waypoint",scope={kind="entity"}}); settle(state.app)
    equal(state.app:view().results.total,1,"A normal query must not inherit a route corridor")
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[1].id,
        changes={target={x=10000,y=10000,z=0}},clearApproach=true}}); settle(state.app)
    action(state.app,{type="query",text="kind = waypoint",scope={kind="entity"}}); settle(state.app)
    equal(state.app:view().results.total,1,"An infeasible route must not make an ordinary waypoint unknown")
    action(state.app,{type="setMode",mode="Memory"}); settle(state.app)
    action(state.app,{type="query",text="",scope={kind="entity"}}); settle(state.app)
    assert(state.app:view().results.total>=1,"Personal visits remain searchable after a draft calculation")
end)

test("Resume after reconnect calculates only pending stops from the current position", function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app)
    action(state.app,{type="skipStop",stopId=plan.stops[1].id}); settle(state.app)
    action(state.app,{type="pauseTrip"}); flush(state)
    local bridge=bridgeFixture(); bridge.position=point(60)
    local restored=withRoads(world({io=state.io,bridge=bridge}))
    action(restored.app,{type="resumeTrip"}); settle(restored.app)
    equal(restored.app.execution.status,"active")
    equal(restored.app.calculation.legs[1].completed,true)
    equal(#restored.app.calculation.legs[1].edges,0)
    equal(restored.app.calculation.boundaries.start.x,60)
    equal(restored.app.calculation.distanceTiles,20)
    equal(restored.app.execution.currentStopId,plan.stops[2].id)
    action(restored.app,{type="startTrip",mode="new"}); settle(restored.app)
    equal(restored.app.execution.skipped[plan.stops[1].id],nil)
    equal(restored.app.calculation.distanceTiles,100)
end)

test("Forgetting the current profile erases both saved generations and private intent", function()
    local state=withRoads(world())
    action(state.app,{type="addWaypoint",name="Erase camp",point=point(45)}); settle(state.app)
    createPlan(state); action(state.app,{type="savePlan",name="Erase route"}); flush(state)
    action(state.app,{type="forgetProfile",confirm=true}); settle(state.app); flush(state)
    local restored=withRoads(world({io=state.io}))
    equal(#restored.app.waypoints,0); equal(#restored.app.library,0); equal(restored.app.plan,nil)
    equal(#restored.app.collections,0); equal(#restored.app.searches,0)
    for _,text in pairs(state.io.files) do
        assert(not text:find("Erase camp",1,true) and not text:find("Erase route",1,true),"Old private segments must be removed or truncated")
    end
end)

test("Applying settings imports enforces the new reveal policy and regex choice", function()
    local state=withRoads(world())
    state.bridge.isExplored=function() return false end
    action(state.app,{type="setSetting",key="map.reveal",value="full",scope="world"}); settle(state.app)
    action(state.app,{type="query",text="Depot"}); settle(state.app)
    equal(state.app:view().results.total,1)
    action(state.app,{type="import",kind="settings",text='{"schema":1,"values":{"map.reveal":"explored","search.regex":false}}'})
    action(state.app,{type="import",kind="settings",apply=true}); settle(state.app)
    equal(state.app:view().results.total,0)
    rejected(state.app,{type="query",text="name MATCHES /Depot/"})
    equal(state.app:view().results.total,0)
end)

test("Remember query preference persists text only while enabled", function()
    local state=world()
    action(state.app,{type="query",text="Depot"}); settle(state.app); flush(state)
    local restored=world({io=state.io})
    equal(restored.app.queryText,"Depot")
    action(restored.app,{type="setSetting",key="search.rememberFilters",value=false,scope="world"}); flush(restored)
    equal(world({io=state.io}).app.queryText,"")
end)

test("Forgetting invalidates queued private publications and clears private inspectors and exports",function()
    local state=withRoads(world())
    action(state.app,{type="addWaypoint",name="SECRET FORGOTTEN CAMP",point=point(40)}); settle(state.app)
    action(state.app,{type="query",text="SECRET FORGOTTEN CAMP"}); settle(state.app)
    local id=state.app.results.rows[1].id
    action(state.app,{type="inspect",id=id})
    action(state.app,{type="export",kind="waypoints",redaction={privateNames=false}})
    action(state.app,{type="selectAll"})
    action(state.app,{type="forgetProfile",confirm=true}); settle(state.app)
    equal(state.app:view().selection.count,0); equal(state.app:view().inspector,nil); equal(state.app:view().exportText,nil)
    action(state.app,{type="pinSelection"}); flush(state)
    local restored=world({io=state.io})
    action(restored.app,{type="query",text="SECRET FORGOTTEN CAMP"}); settle(restored.app)
    equal(restored.app:view().results.total,0)
end)

test("Autosave finishes its active generation and coalesces newer snapshots",function()
    local state=world()
    local original=state.storage.saveJob
    local cancellations=0
    state.storage.saveJob=function(target,kind,value)
        local inner=original(target,kind,value)
        if kind~="waypoints" then return inner end
        local remaining=100
        return {key=inner.key,priority=inner.priority,step=function(budget)
            remaining=remaining-1
            if remaining>0 then return {done=false} end
            return inner.step(budget)
        end,cancel=function() cancellations=cancellations+1; inner.cancel() end}
    end
    for _,name in ipairs({"First camp","Second camp","Third camp"}) do
        action(state.app,{type="addWaypoint",name=name,point=point(40)})
        state.app:flush()
    end
    settle(state.app)
    equal(cancellations,0,"A newer autosave must not cancel the active write")
    local restored=world({io=state.io})
    equal(#restored.app.waypoints,3)
end)

for _,clearKind in ipairs({"createPlan","loadPlan","import"}) do
    for _,pendingSave in ipairs({false,true}) do
        test(clearKind.." keeps execution cleared after immediate shutdown"..(pendingSave and " with an older save in flight" or ""),function()
            local state=withRoads(world())
            createPlan(state)
            action(state.app,{type="savePlan",name="Reusable route"}); settle(state.app)
            action(state.app,{type="startTrip",mode="new"}); settle(state.app)
            action(state.app,{type="pauseTrip"}); flush(state)
            local oldTrip=state.app.execution.id
            equal(assert(state.storage:load("execution")).execution.id,oldTrip)
            if pendingSave then
                local original=state.storage.saveJob
                state.storage.saveJob=function(target,kind,value)
                    local inner=original(target,kind,value)
                    if kind~="execution" then return inner end
                    local remaining=100
                    return {key=inner.key,priority=inner.priority,cancel=inner.cancel,step=function(budget,limit)
                        remaining=remaining-1
                        if remaining>0 then return {done=false} end
                        return inner.step(budget,limit)
                    end}
                end
                action(state.app,{type="pauseTrip"}); state.app:flush(); state.app:tick()
            end
            if clearKind=="createPlan" then
                action(state.app,{type="createPlan",ids={"place:clinic"},origin={mode="current"}})
            elseif clearKind=="loadPlan" then
                action(state.app,{type="loadPlan",planId=state.app.library[1].id,settings="saved"}); settle(state.app)
                action(state.app,{type="applyPreview",previewId=state.app.preview.id})
            else
                action(state.app,{type="export",kind="plan",target="draft"})
                action(state.app,{type="import",kind="plan",text=state.app:view().exportText})
                action(state.app,{type="import",kind="plan",apply=true}); settle(state.app)
                action(state.app,{type="applyPreview",previewId=state.app.preview.id})
            end
            equal(state.app:view().execution,nil,"The user action stops navigation before another tick")
            state.app:shutdown()
            local restored=world({io=state.io})
            equal(restored.app:view().execution,nil,"A stopped trip must remain stopped after reconnect")
            assert(restored.app.plan,"Clearing execution must preserve the replacement planning intent")
        end)
    end
end

test("A route edit persists the paused trip before another navigation tick",function()
    local state=withRoads(world())
    local plan=createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app); flush(state)
    equal(assert(state.storage:load("execution")).execution.status,"active")
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[1].id,changes={label="Revised stop"}}})
    equal(state.app:view().execution.status,"paused")
    state.app:shutdown()
    equal(assert(state.storage:load("execution")).execution.status,"paused","The stored trip must carry the edit's pause")
    local restored=world({io=state.io})
    equal(restored.app.plan.stops[1].label,"Revised stop")
    equal(restored.app.execution.status,"paused")
end)

test("Profile review shutdown keeps the old scoped execution and memory read only",function()
    local state=withRoads(world())
    createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app)
    action(state.app,{type="pauseTrip"}); flush(state); state.app:shutdown()
    local priorExecution=copy(assert(state.storage:load("execution")))
    local priorMemory=copy(assert(state.storage:load("memory")))
    local bridge=bridgeFixture(); bridge.gameHours=1
    local review=world({io=state.io,bridge=bridge})
    equal(review.app.profileNeedsReview,true); equal(review.app.execution,nil)
    review.app:shutdown()
    equal(assert(Json.encode(state.storage:load("execution"))),assert(Json.encode(priorExecution)))
    equal(assert(Json.encode(state.storage:load("memory"))),assert(Json.encode(priorMemory)))
end)

test("Saved vehicle preferences govern loaded route calculations",function()
    local state=withRoads(world())
    createPlan(state); action(state.app,{type="savePlan",name="Detected vehicle"}); settle(state.app)
    state.bridge.vehicleProfile=function() return {id="manual-wide",definition="wide-manual",minWidth=20} end
    action(state.app,{type="setSetting",key="vehicle.manualProfile",value="Wide",scope="world"})
    action(state.app,{type="setSetting",key="vehicle.autoDetect",value=false,scope="world"})
    action(state.app,{type="loadPlan",planId=state.app.library[1].id,settings="saved"}); settle(state.app)
    action(state.app,{type="applyPreview",previewId=state.app.preview.id}); settle(state.app)
    equal(state.app.plan.settings["vehicle.autoDetect"],true)
    equal(state.app:context().vehicle,nil)
    equal(state.app.calculation.feasible,true)
end)

test("A material vehicle change pauses guidance before the old route can be followed",function()
    local state=withRoads(world())
    createPlan(state); action(state.app,{type="startTrip",mode="new"}); settle(state.app)
    equal(state.app.execution.status,"active")
    state.bridge.vehicle={id="wide",definition="Wide",minWidth=20}
    settle(state.app)
    equal(state.app.execution.status,"paused")
    equal(state.app.calculation.feasible,false)
end)

test("A failed private write retries after disk recovery",function()
    local state=world()
    action(state.app,{type="addWaypoint",name="Recovered camp",point=point(40)}); settle(state.app)
    local writer=state.io.api.write
    state.io.api.write=function(path,text)
        if path:find("waypoints.",1,true) then return nil,"temporary fixture disk failure" end
        return writer(path,text)
    end
    state.app:flush(); settle(state.app)
    local retained=false; for _ in pairs(state.app.failedSaves) do retained=true end
    assert(retained,"A failed snapshot must remain pending for retry")
    state.io.api.write=writer
    state.app:flush(); settle(state.app)
    equal(#world({io=state.io}).app.waypoints,1)
end)

test("Changed risk scope starts a separate derivative sighting history",function()
    local state=world()
    local sample={scopeId=state.app.scope.id,mapSignature=state.app.scope.maps,rulesSignature=state.app.scope.rules,
        gameHours=10,cellTiles=8,source="native_player_spotted_list",sightings={{x=8,y=8,z=0}}}
    assert(state.app.risk:observe(sample,{observedRisk=true}).changed)
    state.app.dirtyKinds.risk=true; flush(state)
    local bridge=bridgeFixture(); bridge.identity.rules="new-fixture-rules"
    local restored=world({io=state.io,bridge=bridge})
    sample.rulesSignature="new-fixture-rules"; sample.sightings={{x=80,y=80,z=0}}
    local observed=restored.app.risk:observe(sample,{observedRisk=true})
    equal(observed.changed,true)
    equal(restored.app.risk.scope.rulesSignature,"new-fixture-rules")
end)

test("The installed base snapshot starts enabled without enabling optional external sources",function()
    local bridge=bridgeFixture()
    installSource(bridge,"KnoxAtlas","pz_base_42_21",{entity("reference:base-fixture","Fictional base reference")})
    installSource(bridge,"OptionalFixture","optional_fixture",{entity("reference:optional-fixture","Fictional optional reference")})
    local state=world({bridge=bridge,global={["providers.enabled"]=false}})
    local view=state.app:view()
    equal(source(view,"pz_base_42_21").enabled,true)
    equal(source(view,"pz_base_42_21").localData,true)
    equal(source(view,"optional_fixture").enabled,false)
    equal(view.settings.values["providers.enabled"],false)
    action(state.app,{type="query",text="Fictional base reference"}); settle(state.app)
    equal(state.app:view().results.total,1)
    action(state.app,{type="query",text="Fictional optional reference"}); settle(state.app)
    equal(state.app:view().results.total,0)
    action(state.app,{type="setSource",sourceId="pz_base_42_21",enabled=false}); settle(state.app)
    equal(state.app:view().settings.values["providers.enabled"],false)
    equal(source(state.app:view(),"optional_fixture").enabled,false)
    action(state.app,{type="query",text="Fictional base reference"}); settle(state.app)
    equal(state.app:view().results.total,0)
    flush(state)
    local restored=world({io=state.io,bridge=bridgeFixture(),global={["providers.enabled"]=false}})
    restored.bridge.mods=copy(bridge.mods); restored.bridge.files=copy(bridge.files)
    action(restored.app,{type="refreshSources"}); settle(restored.app)
    equal(source(restored.app:view(),"pz_base_42_21").enabled,false)
    equal(restored.app:view().settings.values["providers.enabled"],false)
end)

test("Public cache persists optional snapshots while the shipped base files remain their offline cache",function()
    local ioFixture=fixtureIO()
    local publicStore=store(ioFixture,{id="fixture-public",world="fixture-world",generation="one",character="public"})
    local bridge=bridgeFixture()
    installSource(bridge,"KnoxAtlas","pz_base_42_21",{entity("reference:base-cache","Fictional base cache")})
    installSource(bridge,"OptionalFixture","optional_fixture",{entity("reference:optional-cache","Fictional retained snapshot")})
    local state=world({io=ioFixture,bridge=bridge,publicStore=publicStore})
    action(state.app,{type="setSource",sourceId="optional_fixture",enabled=true}); settle(state.app); flush(state)
    local saved=assert(publicStore:load("public_packs"),"Public snapshots must be written to the public store")
    equal(saved.cache.pz_base_42_21,nil); equal(saved.checks.pz_base_42_21,nil)
    assert(saved.cache.optional_fixture and saved.checks.optional_fixture,"Optional source data and refresh history must persist")
    state.app:shutdown()
    local restoredBridge=bridgeFixture(); restoredBridge.mods=copy(bridge.mods); restoredBridge.files=copy(bridge.files)
    restoredBridge.files["OptionalFixture/media/knoxatlas/optional_fixture.json"]=nil
    local restored=world({io=ioFixture,bridge=restoredBridge,publicStore=publicStore})
    action(restored.app,{type="query",text="Fictional retained snapshot"}); settle(restored.app)
    equal(restored.app:view().results.total,1,"An approved optional snapshot survives restart from its retained public payload")
    action(restored.app,{type="query",text="Fictional base cache"}); settle(restored.app)
    equal(restored.app:view().results.total,1,"The shipped source is read again after restart")
    local retained=assert(publicStore:load("public_packs"))
    equal(retained.cache.pz_base_42_21,nil); equal(retained.checks.pz_base_42_21,nil)
end)

test("Base distribution facts locate native kitchen rooms without claiming observed loot",function()
    local records=defaultRecords()
    records[#records+1]=entity("item:Base.Hammer","Native hand hammer")
    records[#records+1]=entity("item:Base.Nails","Native global nails")
    records[#records+1]={id="room:native-kitchen",kind="room",name="Native kitchen",properties={category="kitchen"},
        claims={{id="room:kitchen:placement",sourceId="local_game",lineageId="fixture-native-data",evidence="placement",
            applicability="matched",point=point(50)}}}
    records[#records+1]={id="room:wrong-map",kind="room",name="Other map kitchen",properties={category="kitchen"},
        claims={{id="room:wrong:placement",sourceId="local_game",evidence="placement",applicability="matched",
            point={x=60,y=0,z=0,mapId="another-map"}}}}
    local bridge=bridgeFixture(records)
    local classId,allId="location_class:fixture:kitchen","location_class:fixture:all"
    installSource(bridge,"KnoxAtlas","pz_base_42_21",{
        {id=classId,kind="location_class",domain="locations",name="Fictional kitchen source",
            properties={selector="room_type",targetKind="room",roomType="kitchen"},
            claims={{evidence="annotation",applicability="unknown",conditions={serverOverride="unknown"}}}},
        {id=allId,kind="location_class",domain="locations",name="Fictional global source",
            properties={selector="room_type",targetKind="room",roomType="all"}},
        {id="distribution:fixture:tools",kind="distribution",domain="distributions",name="Fictional tools"},
        {id="distribution:fixture:global",kind="distribution",domain="distributions",name="Fictional global items"}
    },{
        {id="fixture:hammer-source",from="item:Base.Hammer",to="distribution:fixture:tools",kind="possible_source",domain="distributions",
            claim={evidence="possible_source",conditions={nativeWeight=4,weightIsProbability=false}}},
        {id="fixture:tools-room",from="distribution:fixture:tools",to=classId,kind="possible_source",domain="locations",
            claim={evidence="possible_source",conditions={containerType="counter",containerPresence="unverified"}}},
        {id="fixture:nails-source",from="item:Base.Nails",to="distribution:fixture:global",kind="possible_source",domain="distributions"},
        {id="fixture:global-room",from="distribution:fixture:global",to=allId,kind="possible_source",domain="locations"}
    })
    local state=withRoads(world({bridge=bridge}))
    action(state.app,{type="select",ids={"place:depot"}})
    local plan=createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app)
    local execution=state.app:view().execution.id
    action(state.app,{type="query",text='id = "item:Base.Hammer"'}); settle(state.app)
    local row=preparedRow(state.app,"item:Base.Hammer")
    equal(row.name,"Native hand hammer"); equal(Candidates.count(row.locationCandidates),1)
    local candidate=Candidates.at(row.locationCandidates,1)
    equal(candidate.locationId,"room:native-kitchen"); equal(candidate.point.x,50); equal(candidate.possible,true)
    equal(candidate.placementEvidence[1].sourceId,"local_game"); equal(candidate.placementEvidence[1].evidence,"placement")
    local weight,container,binding
    for _,claim in ipairs(candidate.evidence) do
        equal(claim.sourceId,"pz_base_42_21"); equal(claim.applicability,"unknown")
        assert(claim.evidence~="observation","Source facts cannot claim current observed loot")
        weight=weight or claim.conditions.nativeWeight
        container=container or claim.conditions.containerType
        if claim.certainty=="class_match_not_container_presence" and claim.conditions.serverOverride then binding=claim end
    end
    equal(weight,4); equal(container,"counter")
    equal(assert(binding).conditions.serverOverride,"unknown"); equal(binding.conditions.eligibility,"unverified")
    equal(binding.conditions.containerPresence,"unverified")
    action(state.app,{type="query",text='id = "item:Base.Nails"'}); settle(state.app)
    equal(Candidates.count(preparedRow(state.app,state.app:view().results.rows[1].id).locationCandidates),0,"Global distribution classes cannot invent mapped rooms")
    action(state.app,{type="setSource",sourceId="pz_base_42_21",domains={"distributions"}}); settle(state.app)
    action(state.app,{type="query",text='id = "item:Base.Hammer"'}); settle(state.app)
    equal(Candidates.count(preparedRow(state.app,state.app:view().results.rows[1].id).locationCandidates),0)
    action(state.app,{type="setSource",sourceId="pz_base_42_21",allDomains=true}); settle(state.app)
    equal(Candidates.count(preparedRow(state.app,state.app:view().results.rows[1].id).locationCandidates),1)
    action(state.app,{type="setSource",sourceId="pz_base_42_21",enabled=false}); settle(state.app)
    equal(Candidates.count(preparedRow(state.app,state.app:view().results.rows[1].id).locationCandidates),0)
    equal(state.app:view().selection.entityIds[1],"place:depot"); equal(state.app:view().selection.count,1)
    equal(state.app:view().plan.id,plan.id); equal(state.app:view().plan.revision,plan.revision)
    equal(state.app:view().execution.id,execution); equal(state.app:view().execution.status,"active")
end)

test("Confirmed forgetting stays asynchronous and shutdown finishes erasure before restart",function()
    local state=world()
    action(state.app,{type="addWaypoint",name="SECRET SHUTDOWN CAMP",point=point(40)}); settle(state.app)
    state.app:observe(visibleInspection(state,"initial-visible-crate","Secret.InitialLoot")); settle(state.app); flush(state)
    equal(state.app:view().memory.summary.knownContainers,1,"A legitimate visible inspection must reach the App before erasure")
    local writes=0
    local writer=state.io.api.write
    state.io.api.write=function(path,text)
        if path:find("/private/",1,true) then writes=writes+1 end
        return writer(path,text)
    end
    action(state.app,{type="forgetProfile",confirm=true})
    equal(queued(state.app:view(),"private-purge"),true,"The confirmation must queue incremental erasure")
    equal(writes,0,"The confirmation must not synchronously rewrite the private store")
    rejected(state.app,{type="addWaypoint",name="Forbidden late camp",point=point(41)})
    rejected(state.app,{type="setSetting",key="map.opacity",value=0.4,scope="world"})
    equal(state.app:observeTransfer({scopeId=state.bridge.identity.id,confirmed=true,containerId="late-container"}),false)
    state.app:observe(visibleInspection(state,"late-visible-crate","Secret.LateLoot"))
    state.app:publish()
    equal(state.app:view().memory.summary.knownContainers,1,"Erasure must reject another legitimate visible inspection")
    state.app:flush()
    equal(writes,0,"Autosave cannot write private state during erasure")
    state.app:shutdown()
    local restored=world({io=state.io})
    action(restored.app,{type="query",text="kind = waypoint"}); settle(restored.app)
    equal(restored.app:view().results.total,0); equal(#restored.app:view().map.markers,0)
    equal(restored.app:view().memory.summary.knownContainers,0)
    for _,text in pairs(state.io.files) do
        assert(not text:find("SECRET SHUTDOWN CAMP",1,true) and not text:find("Forbidden late camp",1,true)
            and not text:find("Secret.LateLoot",1,true) and not text:find("Secret.InitialLoot",1,true),"Shutdown must not leave recoverable private payloads")
    end
end)

test("Partial erasure blocks private edits and autosave until export and retry complete",function()
    local state=world()
    action(state.app,{type="addWaypoint",name="SECRET RETRY CAMP",point=point(40)}); settle(state.app); flush(state)
    local remover,writer=state.io.api.remove,state.io.api.write
    state.io.api.remove=function(path)
        if path:find("waypoints.",1,true) then return nil,"fixture removal failure" end
        return remover(path)
    end
    action(state.app,{type="forgetProfile",confirm=true}); settle(state.app)
    rejected(state.app,{type="addWaypoint",name="Forbidden retry camp",point=point(42)})
    rejected(state.app,{type="query",text="SECRET RETRY CAMP"})
    action(state.app,{type="export",kind="waypoints",redaction={profile=false,privateNames=false}})
    equal(assert(Json.decode(state.app:view().exportText)).records[1].name,"SECRET RETRY CAMP")
    local writes=0
    state.io.api.write=function(path,text)
        if path:find("/private/",1,true) then writes=writes+1 end
        return writer(path,text)
    end
    state.app:flush(); settle(state.app)
    equal(writes,0,"An incomplete erasure cannot recreate private generations")
    equal(state.app:observeTransfer({scopeId=state.bridge.identity.id,confirmed=true,containerId="late-container"}),false)
    state.io.api.remove=remover
    action(state.app,{type="forgetProfile",confirm=true}); settle(state.app)
    action(state.app,{type="addWaypoint",name="Allowed after retry",point=point(43)}); settle(state.app); flush(state)
    local restored=world({io=state.io})
    action(restored.app,{type="query",text="kind = waypoint"}); settle(restored.app)
    equal(restored.app:view().results.total,1); equal(restored.app:view().results.rows[1].name,"Allowed after retry")
    for _,text in pairs(state.io.files) do assert(not text:find("SECRET RETRY CAMP",1,true),"The retry must remove the failed generation") end
end)

test("Tick retries keep one slow native map request until an explicit rebuild replaces it",function()
    local state=world()
    local calls,cancellations,release=0,0,false
    local mapJob=state.bridge.mapJob
    state.bridge.mapJob=function(bridge,map)
        calls=calls+1
        local inner=mapJob(bridge,map)
        return {key=inner.key,priority=inner.priority,signature=inner.signature,
            step=function(budget)
                if not release then return {done=false,progress=0.1} end
                return inner.step(budget)
            end,
            cancel=function() cancellations=cancellations+1; inner.cancel() end}
    end
    state.app:attachMap({width=100,height=100})
    for _=1,250 do state.app:tick() end
    equal(calls,1); equal(cancellations,0); equal(queued(state.app:view(),"local-roads"),true)
    equal(#state.app:view().map.roads,0)
    action(state.app,{type="rebuildLocal"})
    equal(calls,2); equal(cancellations,1,"An explicit rebuild may replace the pending native request")
    release=true; settle(state.app)
    equal(#state.app:view().map.roads,1); equal(state.app:view().map.roads[1].id,"road:main")
end)

test("An unchanged provider check keeps the displayed route calculation and native map",function()
    local bridge=bridgeFixture()
    installSource(bridge,"KnoxAtlas","pz_base_42_21",{entity("reference:unchanged","Unchanged fictional reference")})
    local mapJob=bridge.mapJob
    local mapReads=0
    bridge.mapJob=function(target,map) mapReads=mapReads+1; return mapJob(target,map) end
    local state=withRoads(world({bridge=bridge}))
    createPlan(state)
    local calculation=state.app:view().plan.calculation
    local revision=state.app:view().plan.revision
    action(state.app,{type="refreshSources"}); settle(state.app)
    equal(source(state.app:view(),"pz_base_42_21").status,"not_modified")
    equal(state.app:view().plan.calculation,calculation,"An unchanged check cannot replace the displayed route calculation")
    equal(state.app:view().plan.revision,revision); equal(mapReads,1)
    equal(#state.app:view().map.roads,1)
end)

test("A new private waypoint appears on the map before its background catalog publishes",function()
    local state=world()
    local view=action(state.app,{type="addWaypoint",name="Immediate camp",point=point(35)})
    equal(Catalog.resolve(state.app.catalog,view.map.markers[1].id),nil,"The authored marker appears before its background catalog publication")
    equal(#view.map.markers,1); equal(view.map.markers[1].label,"Immediate camp")
    equal(view.map.markers[1].point.x,35); equal(view.map.markers[1].point.mapId,"fixture-map")
    equal(view.map.markers[1].evidence,"annotation"); equal(view.selection.count,0); equal(view.execution,nil)
    local id=view.map.markers[1].id
    settle(state.app)
    equal(#state.app:view().map.markers,1); equal(state.app:view().map.markers[1].id,id)
end)

test("Source domain removal invalidates every previously bound contribution",function()
    local bridge=bridgeFixture()
    local record=entity("item:Fixture.ProviderOnly","Provider only item"); record.domain="definitions"
    record.properties.definitionOnly="must disappear"
    installSource(bridge,"KnoxAtlas","pz_base_42_21",{record})
    local state=world({bridge=bridge})
    action(state.app,{type="query",text='id = "item:Fixture.ProviderOnly"'}); settle(state.app)
    equal(state.app:view().results.total,1)
    action(state.app,{type="setSource",sourceId="pz_base_42_21",domains={"labels","locations"}}); settle(state.app)
    action(state.app,{type="inspect",id=record.id})
    equal(state.app:view().inspector.entity.properties.definitionOnly,nil)
    action(state.app,{type="setSource",sourceId="pz_base_42_21",domains=Json.array()}); settle(state.app)
    action(state.app,{type="query",text='id = "item:Fixture.ProviderOnly"'}); settle(state.app)
    equal(state.app:view().results.total,0,"No selected source domains means no old cached contribution")
end)

test("Changing source label precedence invalidates the materialized source view",function()
    local bridge=bridgeFixture()
    installSource(bridge,"KnoxAtlas","pz_base_42_21",{entity("item:Tool.Tool","Provider label")})
    local state=world({bridge=bridge})
    action(state.app,{type="inspect",id="item:Tool.Tool"})
    equal(state.app:view().inspector.entity.name,"Tool definition")
    action(state.app,{type="setSource",sourceId="pz_base_42_21",precedence="supplementary"}); settle(state.app)
    action(state.app,{type="inspect",id="item:Tool.Tool"})
    equal(state.app:view().inspector.entity.name,"Provider label")
end)

test("Rebuilding native locations immediately replaces derived source room bindings",function()
    local records={entity("item:Base.Hammer","Hand hammer"),{id="room:old",kind="room",name="Old kitchen",properties={category="kitchen"},
        claims={{id="old-room",sourceId="local_game",evidence="placement",applicability="matched",point=point(50)}}}}
    local bridge=bridgeFixture(records)
    installSource(bridge,"KnoxAtlas","pz_base_42_21",{
        {id="location_class:kitchen",kind="location_class",domain="locations",name="Kitchen source",properties={selector="room_type",targetKind="room",roomType="kitchen"}},
        {id="distribution:tools",kind="distribution",domain="distributions",name="Tools"}
    },{{id="hammer-source",from="item:Base.Hammer",to="distribution:tools",kind="possible_source"},
        {id="kitchen-source",from="distribution:tools",to="location_class:kitchen",kind="possible_source"}})
    local state=world({bridge=bridge})
    action(state.app,{type="query",text='id = "item:Base.Hammer"'}); settle(state.app)
    equal(Candidates.at(preparedRow(state.app,state.app.results.rows[1].id).locationCandidates,1).locationId,"room:old")
    bridge.records[2].id="room:new"; bridge.records[2].claims[1].id="new-room"
    action(state.app,{type="rebuildLocal"}); settle(state.app)
    action(state.app,{type="query",text='id = "item:Base.Hammer"'}); settle(state.app)
    equal(Candidates.at(preparedRow(state.app,state.app.results.rows[1].id).locationCandidates,1).locationId,"room:new")
end)

test("Incidental body damage keeps guidance live and explicit Pause hides stale maneuvers",function()
    local bridge=bridgeFixture()
    bridge.vehicle={id="car",definition="SmallCar",minWidth=2,mass=900,parts={DoorFrontLeft=100,Engine=100}}
    local state=withRoads(world({bridge=bridge}))
    createPlan(state); action(state.app,{type="startTrip",mode="new"}); settle(state.app)
    equal(state.app.execution.status,"active")
    local full=state.app:_routingSignature()
    bridge.vehicle.parts.DoorFrontLeft=90; bridge.position=point(3)
    settle(state.app)
    equal(state.app.execution.status,"active","Door-panel damage does not invalidate the geometric path")
    assert(state.app:_routingSignature()~=full,"Preview/model context still sees changed parts")
    equal(state.app:view().guidance.position.x,3)
    action(state.app,{type="pauseTrip"})
    local paused=state.app:view().guidance
    equal(paused.status,"paused"); equal(paused.maneuver,nil); equal(paused.reversing,nil)
    assert(paused.warning:find("paused",1,true),"Paused guidance must explain its state instead of displaying old turns")
end)

test("Search publishes a useful incomplete batch and invalid input cancels stale work",function()
    local records={}
    for i=1,1000 do records[i]=entity("item:Stream."..string.format("%04d",i),"Hand hammer "..i) end
    local state=world({records=records})
    action(state.app,{type="setSetting",key="performance.maxOps",value=50,scope="session"})
    local prior=state.app.lastValidResults
    action(state.app,{type="query",text="Hamme"})
    local streamed=false
    for _=1,500 do
        state.app:tick()
        local view=state.app:view()
        if view.results.pending and #view.results.rows>0 then
            streamed=true
            equal(view.results.partial,true); equal(view.results.selectionComplete,false)
            rejected(state.app,{type="selectAll"})
            break
        end
    end
    assert(streamed,"Useful rows must be visible before the complete scan finishes")
    rejected(state.app,{type="query",text="kind ="})
    equal(state.app.results,prior,"Invalid input retains the last completed result snapshot")
    for _=1,20 do state.app:tick() end
    assert(state.app:view().results.error,"A canceled older query must not clear the new syntax error")
    equal(state.app.searchPending,false)
end)

local function untilView(app,expected,label)
    for _=1,20000 do
        app:tick()
        if expected(app:view()) then return app:view() end
    end
    error(label.." did not finish within the fixture work limit")
end

local function finishPending(app,key)
    for _,entry in ipairs(app.scheduler.jobs) do
        if entry.job.key==key then
            for _=1,100000 do
                local update=entry.job.step(10000)
                assert(not update.error,update.error)
                if update.done then return entry.completed,update.result end
            end
        end
    end
    error("Missing pending fixture job "..key)
end

local function unfinishedNative()
    local bridge=bridgeFixture()
    function bridge:catalogJob(published)
        local initial=false
        return {key="local-catalog",priority=5,signature="unfinished-native-world",step=function()
            if not initial then
                initial=true
                published({sourceId="local_game",signature="early-definitions",manifest={sourceClass="local"},
                    records=defaultRecords(),relations={},coverage={}})
            end
            if self.publishLarge and not self.largePublished then
                self.largePublished=true
                local records={}
                for i=1,1600 do records[i]=entity("item:bulk"..i,"Public bulk definition "..i,nil) end
                records[#records+1]=entity("item:Tool.Tool","Tool definition",nil)
                published({sourceId="local_game",signature="large-definitions",manifest={sourceClass="local"},
                    records=records,relations={},coverage={}})
            end
            return {done=false,phase="buildings",processed=0,total=1,progress=0.5}
        end}
    end
    local io=fixtureIO()
    local app=App.new(bridge,store(io,bridge:scope()),{})
    return {app=app,bridge=bridge,io=io}
end

test("Private edits publish searchable add rename move and delete while public and native work remain pending",function()
    local state=unfinishedNative()
    untilView(state.app,function() return Catalog.resolve(state.app.catalog,"item:Tool.Tool")~=nil end,"early public definitions")
    assert(state.app.nativePending and queued(state.app:view(),"local-catalog"))
    state.bridge.publishLarge=true
    untilView(state.app,function(view) return queued(view,"catalog-public") end,"larger public indexing")
    action(state.app,{type="addWaypoint",name="Early camp",point=point(35)})
    local id=state.app.waypoints[1].id
    action(state.app,{type="query",text="Early camp"})
    local view=untilView(state.app,function(value) return not state.app.searchPending and value.results.total==1 end,"private add search")
    equal(view.results.rows[1].id,id); assert(state.app.nativePending)
    assert(queued(view,"catalog-public"),"a private edit must finish before the captured large public build")
    action(state.app,{type="editWaypoint",id=id,name="Renamed camp",point=point(250)})
    action(state.app,{type="query",text="Renamed camp"})
    view=untilView(state.app,function(value) return not state.app.searchPending and value.results.total==1 end,"private rename search")
    equal(view.results.rows[1].entity.point.x,250)
    action(state.app,{type="query",text="Early camp"})
    untilView(state.app,function(value) return not state.app.searchPending and value.results.total==0 end,"old name removal")
    action(state.app,{type="deleteWaypoint",id=id})
    untilView(state.app,function() return Catalog.resolve(state.app.catalog,id)==nil end,"private delete publication")
    action(state.app,{type="query",text="Renamed camp"})
    untilView(state.app,function(value) return not state.app.searchPending and value.results.total==0 end,"deleted waypoint search")
    assert(state.app.nativePending and queued(state.app:view(),"local-catalog"))
    equal(state.app.scheduler.failed,0)
end)

test("Continuous observations finish coalesced private catalogs without manufacturing manual versions",function()
    local state=unfinishedNative()
    untilView(state.app,function() return Catalog.resolve(state.app.catalog,"item:Tool.Tool")~=nil end,"early native definitions")
    local manual=state.app.partitions.private
    local signatures={}
    for i=1,120 do
        state.app:observe(visibleInspection(state,"continuous-crate-"..i,"Tool.Tool"))
        state.app:tick()
        signatures[state.app.catalog.signature]=true
    end
    local count=0; for _ in pairs(signatures) do count=count+1 end
    assert(count>2,"completed private generations must publish while observations keep arriving")
    equal(state.app.partitions.private,manual,"memory changes must preserve the manual source content version")
    for _=1,10 do state.app:publish() end
    state.app:_privatePartitions()
    equal(state.app.partitions.private,manual,"view publication cannot manufacture a changed manual source")
    action(state.app,{type="query",text="kind = memory_container"})
    local view=untilView(state.app,function(value) return not state.app.searchPending and value.results.total==120 end,"latest coalesced observations")
    assert(view.results.partial and state.app.nativePending)
    equal(state.app.scheduler.failed,0)
end)

test("Disabling a provider invalidates an in-flight public catalog and rejects its late completion",function()
    local state=world()
    local records={}
    for i=1,400 do records[i]=entity("provider:secret"..i,"Provider secret "..i,nil) end
    installSource(state.bridge,"FixturePack","fixture_pack",records)
    action(state.app,{type="refreshSources"}); settle(state.app)
    action(state.app,{type="setSetting",key="performance.maxOps",value=50})
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=true})
    untilView(state.app,function(view) return queued(view,"catalog-public") and state.app.packPartitions.fixture_pack end,"provider public indexing")
    local stalePublication
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="catalog-public" then stalePublication=entry.completed end end
    assert(stalePublication)
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=false})
    local previous=state.app.catalog
    stalePublication({signature="stale-provider-completion",entitiesById={[records[1].id]=records[1]},ids={records[1].id}},nil)
    equal(state.app.catalog,previous,"late completion cannot restore the disabled provider")
    action(state.app,{type="query",text="Provider secret"})
    local view=settle(state.app)
    equal(view.results.total,0); equal(Catalog.resolve(state.app.catalog,records[1].id),nil)
    equal(source(view,"fixture_pack").status,"disabled")
    equal(state.app.scheduler.failed,0)
end)

test("Forgetting fences late private public composition and search publications",function()
    local records=defaultRecords()
    for i=1,80 do records[#records+1]=entity("item:forget"..i,"Forget fixture "..i,nil) end
    local state=world({records=records})
    action(state.app,{type="setSetting",key="performance.maxOps",value=50})
    action(state.app,{type="addWaypoint",name="Secret lane camp",point=point(35)})
    settle(state.app)
    local oldPrivate=state.app.catalogLanes.private.ready
    local oldPublic=state.app.catalogLanes.public.ready
    action(state.app,{type="editWaypoint",id=state.app.waypoints[1].id,name="Secret pending camp",point=point(40)})
    untilView(state.app,function(view) return queued(view,"catalog-private") end,"pending private index after snapshot preparation")
    local latePrivate
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="catalog-private" then latePrivate=entry.completed end end
    assert(latePrivate)
    untilView(state.app,function(view) return queued(view,"catalog-compose") end,"pending private composition")
    local lateCompose
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="catalog-compose" then lateCompose=entry.completed end end
    action(state.app,{type="rebuildLocal"})
    untilView(state.app,function(view) return queued(view,"catalog-public") end,"pending public replacement")
    local latePublic
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="catalog-public" then latePublic=entry.completed end end
    action(state.app,{type="query",text="Secret"})
    local lateSearch
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="search" then lateSearch=entry.completed end end
    assert(lateSearch)
    action(state.app,{type="forgetProfile",confirm=true})
    local erasedResults=state.app.results
    lateSearch({rows={{id="secret:stale"}},total=1},nil)
    equal(state.app.results,erasedResults,"a late search cannot republish private data during erasure")
    for _,key in ipairs({"catalog-private","catalog-public","catalog-compose","search"}) do equal(queued(state.app:view(),key),false) end
    latePrivate(oldPrivate,nil); latePublic(oldPublic,nil); lateCompose({catalog=oldPrivate,compositionBytes=0},nil)
    settle(state.app)
    action(state.app,{type="query",text="Secret"}); settle(state.app)
    equal(state.app:view().results.total,0); equal(#state.app.waypoints,0)
    equal(state.app.scheduler.failed,0)
end)

test("A pending search uses the configured one millisecond frame budget",function()
    local state=world()
    action(state.app,{type="setSetting",key="performance.batchMs",value=1})
    local original=state.app.scheduler.tick
    local measured
    state.app.scheduler.tick=function(scheduler,maxMs,maxOps) measured=maxMs; return original(scheduler,maxMs,maxOps) end
    action(state.app,{type="query",text="Depot"})
    assert(state.app.searchPending)
    state.app:tick()
    equal(measured,1,"search work obeys the configured normal frame budget")
    settle(state.app)
end)

test("A failed policy refresh keeps the old public view unavailable while private updates continue",function()
    local state=world()
    installPack(state,{entity("provider:secret","Provider private-policy secret",nil)})
    action(state.app,{type="refreshSources"}); settle(state.app)
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=true}); settle(state.app)
    assert(Catalog.resolve(state.app.catalog,"provider:secret"))
    local read=state.bridge.readModFile
    state.bridge.readModFile=function() JobBoundary.fail("temporary fixture discovery failure") end
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=false}); settle(state.app)
    action(state.app,{type="addWaypoint",name="Safe private camp",point=point(35)}); settle(state.app)
    action(state.app,{type="query",text="Provider private-policy secret"}); settle(state.app)
    equal(state.app:view().results.total,0)
    equal(Catalog.resolve(state.app.catalog,"provider:secret"),nil)
    assert(state.app.catalogLanes.publicBlocked,"a failed refresh cannot authorize the retained old source partitions")
    state.bridge.readModFile=read
    action(state.app,{type="refreshSources"}); settle(state.app)
    equal(Catalog.resolve(state.app.catalog,"provider:secret"),nil)
    action(state.app,{type="query",text="Safe private camp"}); settle(state.app)
    equal(state.app:view().results.total,1)
end)

test("Rebuild during initial native indexing settles its replacement and keeps early publications",function()
    local bridge=bridgeFixture()
    local calls=0
    function bridge:catalogJob(published)
        calls=calls+1
        if calls==1 then return completedJob("local-catalog",{},100) end
        local early=false
        return {key="local-catalog",priority=5,signature="replacement-native",step=function()
            if not early then
                early=true
                published({sourceId="local_game",signature="replacement-definitions",manifest={sourceClass="local"},
                    records={entity("item:early","Early replacement definition")},relations={},coverage={}})
                return {done=false,progress=0.5}
            end
            if not self.finishReplacement then return {done=false,progress=0.5} end
            return {done=true,result={sourceId="local_game",signature="replacement-complete",manifest={sourceClass="local"},
                records=defaultRecords(),relations={},coverage={}}}
        end}
    end
    local io=fixtureIO()
    local app=App.new(bridge,store(io,bridge:scope()),{})
    local oldCompletion
    for _,entry in ipairs(app.scheduler.jobs) do if entry.job.key=="local-catalog" then oldCompletion=entry.completed end end
    assert(oldCompletion)
    action(app,{type="rebuildLocal"})
    equal(app.nativePending,true)
    untilView(app,function() return app.partitions.local_game and app.partitions.local_game.records[1].id=="item:early" end,"replacement early definitions")
    equal(app.nativePending,true)
    bridge.finishReplacement=true
    settle(app)
    oldCompletion(nil,"cancelled original job")
    action(app,{type="query",text="Tool definition"}); settle(app)
    equal(app.nativePending,false); equal(app:view().results.total,1); equal(app:view().results.partial,false)
    equal(app:view().status,"Local atlas ready"); equal(app.scheduler.failed,0)
end)

test("A failed native rebuild ends pending indexing and retains its early definitions",function()
    local bridge=bridgeFixture()
    local calls=0
    function bridge:catalogJob(published)
        calls=calls+1
        if calls==1 then return completedJob("local-catalog",{},100) end
        local early=false
        return {key="local-catalog",priority=5,signature="failing-replacement-native",step=function()
            if not early then
                early=true
                published({sourceId="local_game",signature="retained-early-definitions",manifest={sourceClass="local"},
                    records=defaultRecords(),relations={},coverage={}})
                return {done=false,progress=0.5}
            end
            return {done=true,error="fixture native rebuild failure"}
        end}
    end
    local io=fixtureIO()
    local app=App.new(bridge,store(io,bridge:scope()),{})
    action(app,{type="rebuildLocal"}); settle(app)
    equal(app.nativePending,false); equal(queued(app:view(),"local-catalog"),false)
    action(app,{type="query",text="Tool definition"}); settle(app)
    equal(app:view().results.total,1)
    assert(table.concat(app:view().diagnostics.messages,"|"):find("fixture native rebuild failure",1,true))
end)

test("Legitimate visits reach Memory search without unrelated inspections or setting changes",function()
    local state=world()
    state.bridge.position=point(75); settle(state.app)
    action(state.app,{type="setMode",mode="Memory"})
    action(state.app,{type="query",text="kind = memory_visit"})
    local view=settle(state.app)
    equal(#state.app.memory.state.visitOrder,2); equal(view.results.total,2)
    for _,row in ipairs(view.results.rows) do equal(row.entity.kind,"memory_visit") end
    equal(state.app.scheduler.failed,0)
end)

test("Per-source purge persists the remaining allowed external cache and refresh history",function()
    local io=fixtureIO()
    local publicStore=store(io,{id="fixture-public",world="fixture-world",generation="one",character="public"})
    local bridge=bridgeFixture()
    installSource(bridge,"KnoxAtlas","pz_base_42_21",{entity("reference:base","Base cache fixture")})
    installSource(bridge,"FirstPack","first_pack",{entity("provider:first","First cached provider")})
    installSource(bridge,"SecondPack","second_pack",{entity("provider:second","Second cached provider")})
    local state=world({io=io,bridge=bridge,publicStore=publicStore})
    action(state.app,{type="setSource",sourceId="first_pack",enabled=true}); settle(state.app)
    action(state.app,{type="setSource",sourceId="second_pack",enabled=true}); settle(state.app)
    action(state.app,{type="setSource",sourceId="first_pack",enabled=false}); settle(state.app)
    local before=assert(publicStore:load("public_packs"))
    assert(before.cache.first_pack and before.cache.second_pack)
    action(state.app,{type="purgePublic",sourceId="first_pack"}); settle(state.app)
    local saved=assert(publicStore:load("public_packs"))
    equal(saved.cache.first_pack,nil); equal(saved.checks.first_pack,nil)
    equal(saved.cache.pz_base_42_21,nil); equal(saved.checks.pz_base_42_21,nil)
    assert(saved.cache.second_pack and saved.checks.second_pack)
    equal(saved.cache.second_pack.signature,before.cache.second_pack.signature)
    equal(saved.checks.second_pack.checkedAtMs,before.checks.second_pack.checkedAtMs)
    action(state.app,{type="query",text="Second cached provider"}); settle(state.app)
    equal(state.app:view().results.total,1); equal(state.app.scheduler.failed,0)
end)

test("Purging fences discovery and records completions while later explicit refresh remains allowed",function()
    local state=world()
    installSource(state.bridge,"FirstPack","first_pack",{entity("provider:first","First purge provider")})
    installSource(state.bridge,"SecondPack","second_pack",{entity("provider:second","Second purge provider")})
    action(state.app,{type="refreshSources"}); settle(state.app)
    action(state.app,{type="setSource",sourceId="first_pack",enabled=true,policy="manual",intervalHours=48}); settle(state.app)
    action(state.app,{type="setSource",sourceId="second_pack",enabled=true}); settle(state.app)
    action(state.app,{type="setSetting",key="performance.maxOps",value=50})
    for _,key in ipairs({"snapshot-manifests","snapshot-records"}) do
        action(state.app,{type="refreshSources"})
        if key=="snapshot-records" then untilView(state.app,function(view) return queued(view,key) end,"pending source records") end
        local complete,result=finishPending(state.app,key)
        action(state.app,{type="purgePublic",sourceId="first_pack"})
        complete(result,nil)
        settle(state.app)
        equal(state.app.packCache.first_pack,nil); equal(state.app.packChecks.first_pack,nil)
        equal(state.app.packPartitions.first_pack,nil); equal(state.app.sourceLoading,false)
        assert(state.app.packCache.second_pack and state.app.packPartitions.second_pack)
        equal(state.app.sourceConfig.first_pack.enabled,true)
        equal(state.app.sourceConfig.first_pack.policy,"manual"); equal(state.app.sourceConfig.first_pack.intervalHours,48)
        action(state.app,{type="query",text="First purge provider"}); settle(state.app)
        equal(state.app:view().results.total,0)
        action(state.app,{type="refreshSources",sourceId="first_pack"}); settle(state.app)
        assert(state.app.packCache.first_pack and state.app.packPartitions.first_pack)
    end
    equal(state.app.scheduler.failed,0)
end)

local function installShippedBase(bridge)
    local text
    if readFixture then text=readFixture("manifest.json")
    else
        local file=assert(io.open(root.."/Contents/mods/KnoxAtlas/42/media/knoxatlas/manifest.json","rb"))
        text=file:read("*a"); file:close()
    end
    bridge.build="42.22.2"; bridge.mods={"KnoxAtlas"}
    bridge.files["KnoxAtlas/media/knoxatlas/manifest.json"]=text
end

test("A prepared base seeds the empty startup public lane before an older multi-source build completes",function()
    local state=unfinishedNative()
    action(state.app,{type="setSetting",key="performance.maxOps",value=50})
    state.bridge.publishLarge=true
    untilView(state.app,function(view) return queued(view,"catalog-public") and state.app.partitions.local_game end,"initial public build")
    local obsolete
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="catalog-public" then obsolete=entry.completed end end
    assert(obsolete)
    installShippedBase(state.bridge)
    action(state.app,{type="refreshSources"})
    untilView(state.app,function()
        local public=state.app.catalogLanes.public
        return public.ready and public.input and public.input:sub(1,14)=="prepared-seed:"
    end,"prepared startup seed")
    local public=state.app.catalogLanes.public
    local seed=public.ready
    equal(Catalog.count(seed),2452); assert(seed.coverage.partial and seed.coverage.unresolvedRelations>0)
    equal(Catalog.resolve(seed,"item:Tool.Tool"),nil)
    assert(public.busy and queued(state.app:view(),"catalog-public"),"The current full public build must follow the seed")
    obsolete({signature="obsolete-initial-public",ids={},entitiesById={}},nil)
    equal(state.app.catalogLanes.public,public); equal(public.ready,seed)
    local current
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="catalog-public" then current=entry.job end end
    for i=1,20 do state.bridge.position=point(i*75); state.app:tick() end
    local retained
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="catalog-public" then retained=entry.job end end
    equal(retained,current,"Ordinary visits must not repeatedly replace the full public build")
    local baseId=state.app.packPartitions.pz_base_42_21.records[1].id
    action(state.app,{type="query",text='id = "'..baseId..'"'})
    local view=untilView(state.app,function(value) return not state.app.searchPending and value.results.total==1 end,"prepared base query")
    assert(state.app.nativePending and view.results.partial and not view.results.countExact)
    assert(state.app.catalog.resources.accountedBytes<=96*1048576)
    action(state.app,{type="setSetting",key="performance.maxOps",value=10000})
    untilView(state.app,function() return public.ready~=seed and Catalog.resolve(public.ready,"item:Tool.Tool")~=nil end,"complete current multi-source catalog")
    assert(public.input:sub(1,14)~="prepared-seed:")
    action(state.app,{type="setSource",sourceId="pz_base_42_21",enabled=false})
    assert(state.app.catalogLanes.publicBlocked and not state.app.catalogLanes.public.ready,
        "A disabled source must not seed from its still-retained raw partition")
    state.app.scheduler:shutdown()
    equal(state.app.scheduler.failed,0)
end)

test("A prepared base never replaces a nonempty native ready catalog",function()
    local bridge=bridgeFixture()
    installShippedBase(bridge)
    local state=world({bridge=bridge,global={["performance.maxOps"]=10000}})
    local native=state.app.catalogLanes.public.ready
    assert(Catalog.resolve(native,"item:Tool.Tool") and Catalog.count(native)>2452)
    action(state.app,{type="setSetting",key="performance.maxOps",value=50})
    action(state.app,{type="refreshSources"})
    untilView(state.app,function() return not state.app.sourceLoading end,"prepared source recheck")
    equal(state.app.catalogLanes.public.ready,native)
    assert(state.app.catalogLanes.public.input:sub(1,14)~="prepared-seed:")
    state.app.scheduler:shutdown()
    equal(state.app.scheduler.failed,0)
end)

test("An inspected waypoint follows its published identity and clears immediately on deletion",function()
    local state=world()
    action(state.app,{type="addWaypoint",name="Inspector original camp",point=point(35)})
    settle(state.app)
    local id=state.app.waypoints[1].id
    action(state.app,{type="inspect",id=id,matchedBy={"old name"},evidence={"old evidence"}})
    action(state.app,{type="editWaypoint",id=id,name="Inspector moved camp",point=point(250)})
    local view=settle(state.app)
    equal(view.inspector.entity.id,id); equal(view.inspector.entity.name,"Inspector moved camp")
    equal(view.inspector.entity.point.x,250); equal(view.inspector.matchedBy,nil); equal(view.inspector.evidence,nil)
    action(state.app,{type="deleteWaypoint",id=id})
    equal(state.app:view().inspector,nil)
    settle(state.app); equal(state.app:view().inspector,nil)
end)

local function pendingGraph()
    local state=withRoads(world())
    createPlan(state)
    state.app.graph=nil
    state.app:buildGraph()
    return state
end

test("Calculate retains its request and promotes an existing cold graph without restarting construction",function()
    local state=pendingGraph()
    local previous=state.app.calculation
    local graphJob
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="route-graph" then graphJob=entry.job end end
    assert(graphJob and graphJob.priority==30)
    action(state.app,{type="calculate"})
    equal(graphJob.priority,2)
    equal(state.app.calculation,previous,"Old route geometry remains available during requested work")
    action(state.app,{type="calculate"})
    local retained
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="route-graph" then retained=entry.job end end
    equal(retained,graphJob,"Repeated requests retain construction already in progress")
    local view=settle(state.app)
    assert(view.plan.calculation.feasible and state.app.graph)
    equal(view.plan.calculation.graphSignature,state.app.graph.signature)
    equal(state.app.scheduler.failed,0)
end)

test("A first Start trip waits for the graph and starts only after a feasible route publishes",function()
    local state=pendingGraph()
    state.app.calculation=nil
    action(state.app,{type="startTrip",mode="new"})
    equal(state.app.execution,nil)
    local view=settle(state.app)
    assert(view.plan.calculation.feasible and view.execution.status=="active")
    equal(view.execution.planId,view.plan.id)
    equal(state.app.pendingTrip,nil); equal(state.app.scheduler.failed,0)
end)

test("A request made while native roads are pending finishes after their matching graph",function()
    local state=withRoads(world())
    createPlan(state)
    state.app.calculation=nil; state.app.graph=nil
    state.app:attachMap(state.app.mapUI,true)
    action(state.app,{type="startTrip",mode="new"})
    local view=settle(state.app)
    assert(view.plan.calculation.feasible and view.execution.status=="active")
    equal(state.app.scheduler.failed,0)
end)

test("Cancel Preview fences its pending graph callback while preserving the displayed route",function()
    local state=pendingGraph()
    local previous=state.app.calculation
    local original=state.app.plan.stops[1].label
    action(state.app,{type="previewEdit",edit={type="updateStop",stopId=state.app.plan.stops[1].id,changes={label="Cancelled graph preview"}}})
    local previewId=state.app:view().preview.id
    equal(state.app:view().preview.status,"running")
    action(state.app,{type="cancelPreview"})
    settle(state.app)
    equal(state.app:view().preview,nil); equal(state.app.plan.stops[1].label,original)
    equal(state.app.calculation,previous); equal(state.app.execution,nil)
    rejected(state.app,{type="applyPreview",previewId=previewId})
    equal(state.app.scheduler.failed,0)
end)

test("A preview queued behind graph creation still requires an explicit Apply",function()
    local state=pendingGraph()
    local original=state.app.plan.stops[1].label
    action(state.app,{type="previewEdit",edit={type="updateStop",stopId=state.app.plan.stops[1].id,changes={label="Applied graph preview"}}})
    local view=settle(state.app)
    equal(view.preview.status,"ready"); equal(view.plan.stops[1].label,original)
    action(state.app,{type="applyPreview",previewId=view.preview.id})
    equal(state.app:view().plan.stops[1].label,"Applied graph preview")
    equal(state.app.execution,nil); equal(state.app.scheduler.failed,0)
end)

test("Changed plan settings source map vehicle and profile inputs cannot start an obsolete queued trip",function()
    local changes={
        function(state) action(state.app,{type="editPlan",edit={type="updateStop",stopId=state.app.plan.stops[1].id,changes={label="New route intent"}}}) end,
        function(state) action(state.app,{type="setSetting",key="map.reveal",value="full"}) end,
        function(state)
            state.app.packPartitions.road_pack={signature="changed-road-source",roads={{id="road:new-source",points={point(0),point(50)}}}}
            state.app.packRoads=state.app.packPartitions.road_pack.roads; state.app:_mergeRoads()
        end,
        function(state) action(state.app,{type="rebuildLocal"}) end,
        function(state) state.bridge.vehicle={id="replacement-vehicle",definition="different-car",minWidth=4} end,
        function(state) action(state.app,{type="forgetProfile",confirm=true}) end
    }
    for changeIndex,change in ipairs(changes) do
        local state=pendingGraph()
        state.app.calculation=nil
        action(state.app,{type="startTrip",mode="new"})
        change(state); settle(state.app)
        assert(not state.app.execution or state.app.execution.status~="active","Changed inputs cannot start the older trip request, change "..changeIndex)
        equal(state.app.pendingTrip,nil); equal(state.app.scheduler.failed,0)
    end
end)

test("Not-modified source polling and movement retain the queued trip and use the current origin",function()
    local state=pendingGraph()
    state.app.calculation=nil
    action(state.app,{type="startTrip",mode="new"})
    action(state.app,{type="refreshSources"})
    state.bridge.position=point(10)
    state.bridge.vehicle=nil
    local view=settle(state.app)
    assert(view.execution and view.execution.status=="active")
    equal(view.plan.calculation.resolvedOrigin.x,10,"A current-origin route uses the actor position when graph creation finishes")
    equal(state.app.scheduler.failed,0)
end)

test("Pause cancels a queued first-trip start without discarding useful graph work",function()
    local state=pendingGraph()
    state.app.calculation=nil
    action(state.app,{type="startTrip",mode="new"})
    action(state.app,{type="pauseTrip"})
    local view=settle(state.app)
    assert(state.app.graph and view.plan.calculation.feasible)
    equal(view.execution,nil); equal(state.app.pendingTrip,nil)
end)

test("Purge clears ready public data immediately and rejects an older real catalog completion",function()
    local state=world()
    installSource(state.bridge,"FirstPack","first_pack",{entity("provider:first","Purged provider")})
    installSource(state.bridge,"SecondPack","second_pack",{entity("provider:second","Retained provider")})
    action(state.app,{type="refreshSources"}); settle(state.app)
    action(state.app,{type="setSource",sourceId="first_pack",enabled=true}); settle(state.app)
    action(state.app,{type="setSource",sourceId="second_pack",enabled=true}); settle(state.app)
    action(state.app,{type="addWaypoint",name="Private purge camp",point=point(35)}); settle(state.app)
    local privateId=state.app.waypoints[1].id
    action(state.app,{type="setSetting",key="performance.maxOps",value=50})
    state.bridge.records[#state.bridge.records+1]=entity("item:rebuild","New native definition")
    action(state.app,{type="rebuildLocal"})
    untilView(state.app,function(view) return queued(view,"catalog-public") end,"old public catalog with purged source")
    local complete,result=finishPending(state.app,"catalog-public")
    assert(Catalog.resolve(result,"provider:first"))
    action(state.app,{type="purgePublic",sourceId="first_pack"})
    equal(Catalog.resolve(state.app.catalog,"provider:first"),nil)
    assert(Catalog.resolve(state.app.catalog,privateId),"Private catalog remains available immediately")
    complete(result,nil)
    local ready=state.app.catalogLanes.public.ready
    assert(not ready or not Catalog.resolve(ready,"provider:first"),"An older build cannot restore purged public data")
    local view=settle(state.app)
    equal(Catalog.resolve(state.app.catalog,"provider:first"),nil)
    assert(Catalog.resolve(state.app.catalog,"provider:second") and Catalog.resolve(state.app.catalog,privateId))
    action(state.app,{type="refreshSources",sourceId="first_pack"}); settle(state.app)
    assert(Catalog.resolve(state.app.catalog,"provider:first"),"A later explicit refresh may load the installed source again")
    equal(state.app.scheduler.failed,0)
end)

test("Purge finishes affected and cancelled source rows without changing their preferences",function()
    local state=world()
    for _,id in ipairs({"first_pack","second_pack","disabled_pack"}) do installSource(state.bridge,id,id,{entity("provider:"..id,id)}) end
    action(state.app,{type="refreshSources"}); settle(state.app)
    action(state.app,{type="setSource",sourceId="first_pack",enabled=true,policy="manual",precedence="fallback",domains={"definitions"}}); settle(state.app)
    action(state.app,{type="setSource",sourceId="second_pack",enabled=true}); settle(state.app)
    local preferences=assert(Json.encode(state.app.sourceConfig))
    action(state.app,{type="setSetting",key="performance.maxOps",value=50})
    action(state.app,{type="refreshSources"})
    untilView(state.app,function(view) return queued(view,"snapshot-records") end,"source refresh before purge")
    equal(source(state.app:view(),"first_pack").status,"loading")
    action(state.app,{type="purgePublic",sourceId="first_pack"})
    local view=settle(state.app)
    equal(source(view,"first_pack").status,"cleared")
    equal(source(view,"second_pack").status,"cached")
    equal(source(view,"disabled_pack").status,"disabled")
    equal(state.app.sourceLoading,false); equal(assert(Json.encode(state.app.sourceConfig)),preferences)
    equal(state.app.scheduler.failed,0)
end)

test("Authored waypoint fields remain available to editors and invalid floors cannot poison the private catalog",function()
    local state=world()
    local position=point(35); position.z=64
    action(state.app,{type="addWaypoint",name="Floor boundary camp",point=position,note="Keep this note",tags={"authored"},collection="Personal camps",visible=false})
    local view=settle(state.app)
    local waypoint=view.waypoints[1]
    equal(waypoint.note,"Keep this note"); equal(waypoint.tags[1],"authored")
    equal(waypoint.collection,"Personal camps"); equal(waypoint.visible,false)
    equal(waypoint.point.z,64)
    local invalid=point(40); invalid.z=100
    rejected(state.app,{type="addWaypoint",name="Invalid high floor",point=invalid})
    rejected(state.app,{type="editWaypoint",id=waypoint.id,name="Invalid edit",point=invalid})
    view=settle(state.app)
    equal(#view.waypoints,1); equal(view.waypoints[1].name,"Floor boundary camp")
    equal(view.waypoints[1].note,"Keep this note"); equal(view.waypoints[1].point.z,64)
    action(state.app,{type="query",text="Floor boundary camp"}); settle(state.app)
    equal(state.app:view().results.total,1); equal(state.app.scheduler.failed,0)
end)

test("Cancelling the last graph preview returns optional graph work to the background",function()
    local state=pendingGraph()
    action(state.app,{type="calculate",preview=true})
    action(state.app,{type="cancelPreview"})
    local priority
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="route-graph" then priority=entry.job.priority end end
    assert(priority and priority>=4,"cancelled graph work must release interactive priority")
    settle(state.app)
    equal(state.app:view().preview,nil)
end)

test("Graph failure terminates waiting previews and cannot start a queued trip",function()
    for _,preview in ipairs({true,false}) do
        local state=pendingGraph()
        action(state.app,preview and {type="calculate",preview=true} or {type="startTrip",mode="new"})
        for _,entry in ipairs(state.app.scheduler.jobs) do
            if entry.job.key=="route-graph" then entry.job.step=function() return {done=true,error="Fixture graph failure"} end end
        end
        settle(state.app)
        if preview then
            equal(state.app:view().preview.status,"conflict")
            equal(state.app:view().preview.conflicts[1].message,"Fixture graph failure")
        else equal(state.app:view().execution,nil); equal(state.app.pendingTrip,nil) end
        assert(not state.app.routeRequests[preview and "route-preview" or "route-calculate"])
    end
end)

test("A route request promotes street acquisition and graph construction after metadata becomes ready",function()
    local state=withRoads(world())
    createPlan(state)
    state.app.graph=nil; state.app.roadLoadPending=true
    for _,key in ipairs({"native-roads","road-map-index"}) do
        state.app.scheduler:submit({key=key,priority=5,step=function() return {done=false} end})
    end
    action(state.app,{type="calculate",preview=true})
    for _,entry in ipairs(state.app.scheduler.jobs) do
        if entry.job.key=="native-roads" or entry.job.key=="road-map-index" then equal(entry.job.priority,2) end
    end
    state.app.scheduler:cancel("native-roads"); state.app.scheduler:cancel("road-map-index")
    state.app.roadLoadPending=false; state.app:buildGraph()
    local priority
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="route-graph" then priority=entry.job.priority end end
    equal(priority,2,"matching metadata completion retains the user's interactive request")
    settle(state.app)
    equal(state.app:view().preview.status,"ready")
end)

test("Native exit callbacks drain queued state before Lua reset and preserve the disconnect UI",function()
    local previousEvents,previousAtlas,previousDisconnect,previousPlayer=Events,KnoxAtlas,ISServerDisconnectUI_OnServerDisconnectUI,getPlayer
    local nativeRequire=require
    local ok,failure=pcall(function()
        local events={}
        for _,name in ipairs({"OnCreatePlayer","OnConnected","OnGameStart","OnTickEvenPaused","OnMainMenuEnter","OnSave","OnPostSave","OnDisconnect"}) do
            local event={callbacks={}}
            event.Add=function(callback) event.callbacks[#event.callbacks+1]=callback end
            event.fire=function() for _,callback in ipairs(event.callbacks) do callback() end end
            events[name]=event
        end
        Events=events; KnoxAtlas=nil; getPlayer=nil; ISServerDisconnectUI_OnServerDisconnectUI=nil
        local disconnectState,stockRequired,stockCalls
        stockRequired,stockCalls=0,0
        local token={native="argument"}
        require=function(name)
            if name=="KnoxAtlas/UI" then return {} end
            if name=="ISUI/ISServerDisconnectUI" then
                stockRequired=stockRequired+1
                ISServerDisconnectUI_OnServerDisconnectUI=function(...)
                    stockCalls=stockCalls+1
                    equal(select("#",...),4,"The stock callback receives nil arguments too")
                    local reason,empty,argument,trailing=...
                    equal(reason,"connection_lost"); equal(empty,nil); equal(argument,token); equal(trailing,nil)
                    equal(disconnectState.app.running,false,"Drain must finish before native disconnect UI construction")
                    equal(#assert(disconnectState.storage:load("waypoints")).records,1)
                    return nil,"native-ui",nil,"tail",nil
                end
                return true
            end
            return nativeRequire(name)
        end
        local atlas=require "KnoxAtlas"
        require=nativeRequire
        equal(stockRequired,1,"The missing stock callback is loaded before wrapping")
        local state=world()
        atlas.apps[0]=state.app
        action(state.app,{type="addWaypoint",name="Last edit before Quit",point=point(40)})
        events.OnSave.fire()
        equal(state.storage:load("waypoints"),nil,"Ordinary saves queue work without blocking")
        equal(state.app.running,true)
        events.OnPostSave.fire()
        local restored=world({io=state.io})
        equal(#restored.app.waypoints,1,"Post-save drains the edit without another tick")
        equal(restored.app.waypoints[1].name,"Last edit before Quit")
        local writes=0
        local writer=state.io.api.write
        state.io.api.write=function(path,text) writes=writes+1; return writer(path,text) end
        state.app:shutdown(); events.OnPostSave.fire(); events.OnMainMenuEnter.fire()
        equal(writes,0,"Duplicate exit notifications cannot save a stopped app again")
        local disconnected=world()
        atlas.apps[0]=disconnected.app
        action(disconnected.app,{type="addWaypoint",name="Explicit disconnect",point=point(50)})
        events.OnDisconnect.fire()
        equal(#world({io=disconnected.io}).app.waypoints,1,"Explicit disconnect drains before callback reset")
        disconnectState=world()
        atlas.apps[0]=disconnectState.app
        action(disconnectState.app,{type="addWaypoint",name="Connection lost",point=point(60)})
        for _,event in pairs(events) do event.callbacks={} end
        local atlasWrapper=ISServerDisconnectUI_OnServerDisconnectUI
        local otherWrapper=function(...) return atlasWrapper(...) end
        ISServerDisconnectUI_OnServerDisconnectUI=otherWrapper
        local function collect(...) return {count=select("#",...),...} end
        local returned=collect(ISServerDisconnectUI_OnServerDisconnectUI("connection_lost",nil,token,nil))
        equal(returned.count,5); equal(returned[1],nil); equal(returned[2],"native-ui"); equal(returned[3],nil); equal(returned[4],"tail"); equal(returned[5],nil)
        equal(stockCalls,1); equal(ISServerDisconnectUI_OnServerDisconnectUI,otherWrapper,"Shutdown preserves another mod's wrapper")
        equal(#world({io=disconnectState.io}).app.waypoints,1,"Connection lost drains even after native event reset")
    end)
    require=nativeRequire
    Events=previousEvents; KnoxAtlas=previousAtlas; ISServerDisconnectUI_OnServerDisconnectUI=previousDisconnect; getPlayer=previousPlayer
    assert(ok,failure)
end)

test("Road chip edits preserve identity through preview apply save and restart",function()
    local state=withRoads(world())
    local original=createPlan(state)
    action(state.app,{type="editPlan",edit={type="addRoad",choice={id="chosen-section",fromStopId="origin",toStopId=original.stops[1].id,
        mode="must",direction="forward",anchor={entry=point(5),exit=point(10)}}}})
    settle(state.app)
    action(state.app,{type="previewEdit",edit={type="updateRoad",choice={id="chosen-section",fromStopId="origin",toStopId=original.stops[1].id,
        mode="prefer",direction="either",anchor={entry=point(5),exit=point(15)}}}})
    local view=settle(state.app)
    equal(view.preview.status,"ready"); equal(#state.app.plan.roads,1); equal(state.app.plan.roads[1].mode,"must")
    action(state.app,{type="applyPreview",previewId=view.preview.id})
    equal(#state.app.plan.roads,1); equal(state.app.plan.roads[1].id,"chosen-section")
    equal(state.app.plan.roads[1].mode,"prefer"); equal(state.app.plan.roads[1].anchor.exit.x,15)
    local revision=state.app.plan.revision
    rejected(state.app,{type="editPlan",edit={type="updateRoad",roadId="chosen-section",changes={id="replacement"}}})
    rejected(state.app,{type="editPlan",edit={type="updateRoad",roadId="chosen-section",changes={fromStopId=original.stops[2].id}}})
    equal(state.app.plan.revision,revision); equal(#state.app.plan.roads,1)
    action(state.app,{type="savePlan",name="Road choice"}); flush(state)
    local restored=world({io=state.io})
    equal(#restored.app.plan.roads,1); equal(restored.app.plan.roads[1].id,"chosen-section")
    equal(restored.app.plan.roads[1].direction,"either"); equal(restored.app.plan.roads[1].mode,"prefer")
end)

test("Ordinary stop notes labels tags and dwell reuse every compatible route path",function()
    local state=withRoads(world())
    action(state.app,{type="createPlan",targets={{point=point(20)},{point=point(40)},{point=point(60)},{point=point(80)}}})
    settle(state.app)
    local exactness=state.app.calculation.exactness
    local stop=state.app.plan.stops[2]
    action(state.app,{type="previewEdit",edit={type="updateStop",stopId=stop.id,changes={note="Bring a bag",label="Depot entrance",tags={"supplies"},durationSeconds=25}}})
    local view=settle(state.app); local calculation=view.preview.calculation
    equal(view.preview.status,"ready"); equal(calculation.search.states,0); equal(#calculation.changedLegIds,0)
    equal(calculation.plannedDwellSeconds,25); equal(calculation.legs[2].durationSeconds,25); equal(calculation.exactness,exactness)
    for _,leg in ipairs(calculation.legs) do assert(leg.reused,"Every unaffected path must be reused") end
    action(state.app,{type="applyPreview",previewId=view.preview.id})
    equal(state.app.plan.stops[2].note,"Bring a bag"); equal(state.app.plan.stops[2].label,"Depot entrance")
end)

test("Moving a stop recalculates its adjacent legs and keeps unaffected geometry",function()
    local state=withRoads(world())
    action(state.app,{type="createPlan",targets={{point=point(20)},{point=point(40)},{point=point(60)},{point=point(80)}}})
    settle(state.app)
    local before=copy(state.app.calculation)
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=state.app.plan.stops[2].id,changes={target=point(45)}}})
    settle(state.app)
    local after=state.app.calculation
    equal(after.feasible,true); equal(after.distanceTiles,80); equal(#after.changedLegIds,2)
    equal(after.legs[1].reused,true); equal(after.legs[2].reused,false); equal(after.legs[3].reused,false); equal(after.legs[4].reused,true)
    equal(assert(Json.encode(after.legs[1].geometry)),assert(Json.encode(before.legs[1].geometry)))
    equal(assert(Json.encode(after.legs[4].geometry)),assert(Json.encode(before.legs[4].geometry)))
    equal(after.exactness,"best_within_retained_route")
end)

test("Unscoped reorder commands reuse legs whose stable endpoint relation survives",function()
    local state=withRoads(world())
    action(state.app,{type="createPlan",targets={{point=point(20)},{point=point(40)},{point=point(60)},{point=point(80)}}})
    settle(state.app)
    action(state.app,{type="previewEdit",edit={type="moveStop",stopId=state.app.plan.stops[1].id,index=2}})
    local view=settle(state.app); local calculation=view.preview.calculation
    equal(view.preview.status,"ready"); equal(calculation.distanceTiles,120); equal(#calculation.changedLegIds,3)
    equal(calculation.legs[4].reused,true); equal(calculation.legs[4].fromStopId,state.app.plan.stops[3].id)
    action(state.app,{type="applyPreview",previewId=view.preview.id}); equal(state.app.plan.stops[1].target.x,40)
end)

test("A long reorder keeps compatible internal legs and their owning road obligations",function()
    local state=withRoads(world())
    action(state.app,{type="createPlan",targets={{point=point(20)},{point=point(40)},{point=point(60)},{point=point(80)},{point=point(90)},{point=point(100)}}})
    settle(state.app)
    local stops=copy(state.app.plan.stops)
    action(state.app,{type="editPlan",edit={type="addRoad",choice={id="internal-section",fromStopId=stops[2].id,toStopId=stops[3].id,
        mode="must",direction="forward",anchor={entry=point(45),exit=point(50)}}}})
    settle(state.app)
    action(state.app,{type="previewEdit",edit={type="moveStop",stopId=stops[1].id,index=4}})
    local view=settle(state.app); local calculation=view.preview.calculation
    equal(view.preview.status,"ready"); equal(calculation.distanceTiles,220); equal(#calculation.changedLegIds,3)
    equal(calculation.legs[2].reused,true); equal(calculation.legs[3].reused,true); equal(calculation.legs[6].reused,true)
    equal(calculation.legs[2].obligations[1].id,"internal-section")
    equal(calculation.legs[2].fromStopId,stops[2].id); equal(calculation.legs[2].toStopId,stops[3].id)
    equal(calculation.exactness,"best_within_retained_route")
end)

test("Optimize rejects stale completion and stale Apply under the ordinary preview context",function()
    local changes={
        function(state) state.bridge.vehicle={id="changed-vehicle",mass=9000} end,
        function(state) state.app.scope.rules="revised-rules" end,
        function(state) state.app.graph.signature="revised-graph" end,
        function(state) action(state.app,{type="setSetting",key="map.reveal",value="full",scope="session"}) end,
        function(state) state.app.roadInputs="revised-road-inputs" end
    }
    for _,change in ipairs(changes) do
        for _,afterReady in ipairs({false,true}) do
            local state=withRoads(world()); createPlan(state)
            action(state.app,{type="optimize"})
            local id=state.app.preview.id
            if afterReady then settle(state.app); equal(state.app.preview.status,"ready") end
            change(state)
            if not afterReady then settle(state.app) end
            rejected(state.app,{type="applyPreview",previewId=id})
            equal(state.app.plan.stops[1].targetId,"place:depot")
        end
    end
end)

test("Undo recalculates cached intent under the current vehicle restrictions",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[1].id,changes={label="Revised"}}})
    settle(state.app)
    state.bridge.vehicle={id="wide-vehicle",minWidth=20}
    action(state.app,{type="undo"}); settle(state.app)
    equal(state.app.plan.stops[1].label,"Depot"); equal(state.app.calculation.feasible,false)
end)

test('Hostile route imports reject in staging and preserve the active plan and named library',function()
    local state=withRoads(world())
    local current=createPlan(state)
    action(state.app,{type='savePlan',name='Preserved route'})
    local before=assert(Json.encode(state.app:view().plan))
    local library=assert(Json.encode(state.app:view().library))
    local mutations={
        function(value) value.blocks={{x=10,y=0,radius='closed'}} end,
        function(value) value.blocks={hidden={x=10,y=0,radius=5}} end,
        function(value) value.blocks={{x1=5,y1=-2,x2='15',y2=2}} end,
        function(value) value.blocks={{points={{x=5,y=-2},{x=15,y=-2}}}} end,
        function(value) value.settings['route.highways']='please_exclude' end,
        function(value) value.settings.respectManualBlocks='false' end,
        function(value) value.settings.excludedRegions={danger=1} end,
        function(value) value.settings.weights={distance=-1} end,
        function(value) value.settings.maxRouteStates='malformed-data' end,
        function(value) value.vehicleProfile={minWidth='wide'} end,
        function(value) value.stops[1].locked='true' end,
        function(value) value.stops[1].target.z=0.5 end,
        function(value) value.stops[1].id='' end,
        function(value) value.stops[1].dependsOn={value.stops[2].id} end
    }
    for _,mutate in ipairs(mutations) do
        local value=copy(current); mutate(value)
        rejected(state.app,{type='import',kind='plan',text=assert(Json.encode(value))})
        equal(state.app.importPreview,nil,'invalid plan cannot produce an import preview')
        equal(state.app._importStaging,nil,'invalid plan cannot remain staged')
        equal(assert(Json.encode(state.app:view().plan)),before,'rejected import keeps the active plan')
        equal(assert(Json.encode(state.app:view().library)),library,'rejected import keeps named routes')
    end
    action(state.app,{type='import',kind='plan',text=assert(Json.encode(current))})
    assert(state.app.importPreview,'a valid route must still reach explicit import review')
    equal(assert(Json.encode(state.app:view().plan)),before,'successful staging also preserves the active plan')
    action(state.app,{type='import',kind='plan',cancel=true})
end)

test('An imported upper-floor road remains a conflict without replacing the active draft',function()
    local state=withRoads(world())
    local current=createPlan(state)
    local value=copy(current)
    value.roads={{id='upper-floor-section',fromStopId='origin',toStopId=value.stops[1].id,
        mode='must',direction='forward',order=1,anchor={entry={x=5,y=0,z=1},exit={x=15,y=0,z=1},tolerance=0}}}
    action(state.app,{type='import',kind='plan',text=assert(Json.encode(value))})
    equal(state.app:view().plan.id,current.id,'import review preserves current intent')
    action(state.app,{type='import',kind='plan',apply=true})
    local view=settle(state.app)
    assert(view.preview and view.preview.calculation and not view.preview.calculation.feasible,'a ground-only fixture cannot traverse the imported upper-floor section')
    equal(view.plan.id,current.id,'an incompatible template cannot replace the valid active draft')
    equal(view.preview.plan.roads[1].id,'upper-floor-section','the unavailable road intent remains visible in review')
    local reviewed=false
    for _,conflict in ipairs(view.preview.calculation.conflicts or {}) do
        if conflict.code=='road_needs_review' then reviewed=true end
    end
    assert(reviewed,'the wrong-floor road must require review instead of substituting ground geometry')
    rejected(state.app,{type='applyPreview',previewId=view.preview.id})
    equal(state.app.plan.id,current.id)
end)

test("Exploration membership refreshes on native no-op and Calculate while unchanged membership retains graph and paths",function()
    local bridge=bridgeFixture(); local explored=0
    bridge.isExplored=function(_,p) return p.y==explored end
    bridge.mapJob=function()
        return completedJob("local-roads",{signature="stable-native-geometry",roads={
            {id="road:lower",sourceId="local_streets",width=10,points={point(0,0),point(100,0)}},
            {id="road:upper",sourceId="local_streets",width=10,points={point(0,10),point(100,10)}}}})
    end
    local state=withRoads(world({bridge=bridge})); createPlan(state)
    local graph,calculation=state.app.graph,state.app.calculation
    equal(#graph.roads,1); assert(graph.roadsById["road:lower"])
    action(state.app,{type="rebuildLocal"}); settle(state.app)
    equal(state.app.graph,graph); equal(state.app.calculation,calculation)
    explored=10
    action(state.app,{type="rebuildLocal"}); settle(state.app)
    assert(state.app.graph~=graph and state.app.graph.roadsById["road:upper"] and not state.app.graph.roadsById["road:lower"])
    equal(#state.app.graph.roads,1,"Equal counts do not mean equal explored membership")
    graph=state.app.graph; explored=0
    action(state.app,{type="calculate"}); settle(state.app)
    assert(state.app.graph~=graph and state.app.graph.roadsById["road:lower"] and not state.app.graph.roadsById["road:upper"])
    graph,calculation=state.app.graph,state.app.calculation
    action(state.app,{type="calculate"}); settle(state.app)
    equal(state.app.graph,graph); equal(state.app.calculation.legs[1].signature,calculation.legs[1].signature)
    equal(state.app.scheduler.failed,0)
end)

test("Cold exploration filtering runs inside the budgeted job",function()
    local state=withRoads(world()); local probes=0
    state.bridge.isExplored=function() probes=probes+1; return true end
    state.app:buildGraph()
    equal(probes,0,"Scheduling a graph does not synchronously walk road points")
    local job
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="route-graph" then job=entry.job end end
    assert(job); local result=job.step(1)
    assert(not result.done); assert(probes<=1,"A single operation cannot filter the whole network")
    settle(state.app); equal(state.app.scheduler.failed,0)
end)

test("Exploration permission changes reject ready previews and terminate pending graph requests",function()
    local state=withRoads(world());createPlan(state)
    local grid=state.bridge.explorationGrid
    assert(state.app:calculate(nil,true,copy(state.app.plan)));settle(state.app)
    local preview=state.app.preview
    equal(preview.status,"ready")
    state.bridge.explorationGrid=function() return nil,"fixture-map-disallowed" end
    rejected(state.app,{type="applyPreview",previewId=preview.id})
    equal(state.app.preview,preview,"A rejected preview must preserve the review")
    state.bridge.explorationGrid=grid
    assert(state.app:calculate(nil,true,copy(state.app.plan)))
    equal(state.app.routeRequests["route-preview"].phase,"graph")
    state.bridge.explorationGrid=function() return nil,"fixture-map-disallowed" end
    settle(state.app)
    equal(state.app.routeRequests["route-preview"],nil,"A revoked graph request must finish")
    equal(state.app.preview.status,"conflict");equal(state.app.graphBuild,nil)
end)

test("Append saved stops is an explicit preview preserving draft intent and remapping every owning identity",function()
    local state=withRoads(world()); local saved=createPlan(state)
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=saved.stops[2].id,changes={dependsOn={saved.stops[1].id}}}})
    for i,relation in ipairs({{from="origin",to=saved.stops[1].id,a=5,b=10},{from=saved.stops[1].id,to=saved.stops[2].id,a=40,b=50}}) do
        action(state.app,{type="editPlan",edit={type="addRoad",road={id="saved-road-"..i,mode="must",direction="forward",fromStopId=relation.from,toStopId=relation.to,
            anchor={entry=point(relation.a),exit=point(relation.b)}}}})
    end
    settle(state.app); action(state.app,{type="savePlan",name="Append source"}); settle(state.app)
    local savedId=state.app.plan.id
    action(state.app,{type="createPlan",ids={"place:depot"},origin={mode="fixed",point=point(0)}}); settle(state.app)
    local before=copy(state.app.plan); local draftId=before.id
    action(state.app,{type="appendPlan",planId=savedId,preview=true})
    equal(#state.app.plan.stops,1); equal(state.app.plan.id,draftId)
    local preview=state.app.preview; equal(preview.kind,"append"); equal(#preview.plan.stops,3); equal(#preview.plan.roads,2)
    equal(assert(Json.encode(preview.plan.settings)),assert(Json.encode(before.settings)))
    equal(assert(Json.encode(preview.plan.origin)),assert(Json.encode(before.origin)))
    equal(assert(Json.encode(preview.plan.vehicleProfile)),assert(Json.encode(before.vehicleProfile)))
    equal(assert(Json.encode(preview.plan.blocks)),assert(Json.encode(before.blocks)))
    local first,second=preview.plan.stops[2],preview.plan.stops[3]
    assert(first.id~=saved.stops[1].id and first.id~=before.stops[1].id); equal(second.dependsOn[1],first.id)
    equal(preview.plan.roads[1].fromStopId,before.stops[1].id); equal(preview.plan.roads[1].toStopId,first.id)
    equal(preview.plan.roads[2].fromStopId,first.id); equal(preview.plan.roads[2].toStopId,second.id)
    assert(preview.plan.roads[1].id~="saved-road-1" and #preview.warnings>0)
    action(state.app,{type="cancelPreview"}); equal(#state.app.plan.stops,1)
    action(state.app,{type="appendPlan",planId=savedId,preview=true}); settle(state.app)
    action(state.app,{type="applyPreview",previewId=state.app.preview.id}); settle(state.app)
    equal(state.app.plan.id,draftId); equal(#state.app.plan.stops,3); equal(#state.app.plan.roads,2)
    action(state.app,{type="appendPlan",planId=savedId,preview=true}); local stale=state.app.preview.id
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=state.app.plan.stops[1].id,changes={label="Changed draft"}}})
    rejected(state.app,{type="applyPreview",previewId=stale}); settle(state.app)
end)

test("Current preference loading preserves authored round trips exclusions and hard restrictions",function()
    local state=withRoads(world()); local saved=createPlan(state)
    action(state.app,{type="editPlan",edit={type="settings",settings={returnToOrigin=true,excludedRegions={"private-zone"},requireKnownClearance=true,turnPenaltyCost=8}}})
    settle(state.app); action(state.app,{type="savePlan",name="Authored intent"}); settle(state.app)
    action(state.app,{type="setSetting",key="route.turnPenalty",value=3,scope="session"})
    action(state.app,{type="loadPlan",planId=saved.id,settings="current"})
    local settings=state.app.preview.plan.settings
    equal(settings.returnToOrigin,true); equal(settings.excludedRegions[1],"private-zone"); equal(settings.requireKnownClearance,true)
    equal(settings.turnPenaltyCost,3); equal(settings["route.turnPenalty"],3)
end)

test("Walking suppresses actual vehicles and manual planning requires a real script without inventing capabilities",function()
    local state=withRoads(world()); state.bridge.vehicle={id="actual-wide-car",definition="Actual",minWidth=30,maxSpeed=120}
    action(state.app,{type="createPlan",ids={"place:depot"},vehicle="walking"}); settle(state.app)
    equal(state.app.plan.vehicleProfile.preference,"walking"); equal(state.app:context().vehicle,nil); equal(state.app.calculation.feasible,true)
    local id=state.app.plan.id
    rejected(state.app,{type="createPlan",ids={"place:depot"},vehicle="manual"}); equal(state.app.plan.id,id)
    state.bridge.vehicleProfile=function(_,name) if name=="Base.SmallCar" then return {definition=name,provenance="manually_selected_script_definition"} end end
    action(state.app,{type="setSetting",key="vehicle.manualProfile",value="Base.SmallCar",scope="session"})
    action(state.app,{type="createPlan",ids={"place:depot"},vehicle="manual"}); settle(state.app)
    equal(state.app:context().vehicle.definition,"Base.SmallCar"); equal(state.app:context().vehicle.maxSpeed,nil)
    action(state.app,{type="createPlan",ids={"place:depot"},vehicle="current"}); settle(state.app)
    equal(state.app:context().vehicle.definition,"Actual"); equal(state.app.calculation.feasible,false)
end)

test("A 300-stop route imports and persists under the advertised route limit",function()
    local state=withRoads(world()); action(state.app,{type="setSetting",key="route.maxStops",value=300,scope="session"})
    local targets={}; for i=1,300 do targets[i]={point=point(20)} end
    action(state.app,{type="createPlan",targets=targets}); settle(state.app)
    action(state.app,{type="export",kind="plan",target="draft"})
    action(state.app,{type="import",kind="plan",text=state.app.exportText}); settle(state.app)
    action(state.app,{type="import",kind="plan",apply=true}); settle(state.app); equal(#state.app.plan.stops,300)
    flush(state); local restored=world({io=state.io}); equal(#restored.app.plan.stops,300)
end)

local function largeWaypointImport()
    local records=Json.array()
    for i=1,300 do records[i]={name="Imported camp "..i,note=string.rep("n",64),point=point(i)} end
    return assert(Json.encode({schema=1,kind="waypoints",records=records}))
end

test("Large imports validate and prepare under jobs and only the reviewed ID can apply",function()
    local state=world(); local text=largeWaypointImport()
    action(state.app,{type="import",kind="waypoints",text=text})
    equal(state.app.importPreview.status,"running"); equal(#state.app.waypoints,0)
    local firstId=state.app.importPreview.id
    rejected(state.app,{type="import",kind="waypoints",apply=true,previewId=firstId})
    local job
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="import-stage" then job=entry.job end end
    assert(job and not job.step(1).done,"One budget unit cannot decode and normalize the complete import")
    settle(state.app); equal(state.app.importPreview.status,"ready"); equal(#state.app.waypoints,0)
    action(state.app,{type="import",kind="waypoints",text=text}); local secondId=state.app.importPreview.id
    rejected(state.app,{type="import",kind="waypoints",apply=true,previewId=firstId})
    rejected(state.app,{type="import",kind="waypoints",cancel=true,previewId=firstId})
    equal(state.app.importPreview.id,secondId); settle(state.app)
    action(state.app,{type="import",kind="waypoints",apply=true,previewId=secondId})
    equal(state.app.importPreview.status,"applying"); equal(#state.app.waypoints,0)
    settle(state.app); equal(#state.app.waypoints,300); equal(state.app.importPreview,nil)
    flush(state); local restored=world({io=state.io}); equal(#restored.app.waypoints,300)
end)

test("Cancelled import completions and intervening waypoint edits cannot publish prepared rows",function()
    local state=world(); local text=largeWaypointImport()
    action(state.app,{type="import",kind="waypoints",text=text})
    local completed,result=finishPending(state.app,"import-stage")
    action(state.app,{type="import",cancel=true,previewId=state.app.importPreview.id})
    completed(result,nil); equal(state.app.importPreview,nil); equal(state.app._importStaging,nil)
    action(state.app,{type="import",kind="waypoints",text=text}); settle(state.app)
    action(state.app,{type="import",kind="waypoints",apply=true,previewId=state.app.importPreview.id})
    completed,result=finishPending(state.app,"import-stage")
    action(state.app,{type="addWaypoint",name="Concurrent camp",point=point(999)})
    completed(result,nil)
    equal(#state.app.waypoints,1); equal(state.app.waypoints[1].name,"Concurrent camp")
    equal(state.app.importPreview.status,"error"); equal(state.app._importStaging,nil)
    action(state.app,{type="import",cancel=true}); settle(state.app)
end)

test("Future world and global records stay quarantined before recognized nested fields activate",function()
    local io=fixtureIO(); local bridge=bridgeFixture(); local storage=store(io,bridge:scope())
    local future={settings={schema=1,values={["route.objective"]="fuel"},nested={schema=2}},
        waypoints={schema=2,records={false}},library={schema=2,plans={false}},memory={schema=2,state={broken=true}},
        draft={schema=2,plan={id="future-plan"}},execution={schema=2,execution={id="future-trip"}}}
    local originalLoad=storage.load
    storage.load=function(self,kind)
        if future[kind] then return copy(future[kind]),{readOnly=true,state="future",raw=assert(Json.encode(future[kind]))} end
        return originalLoad(self,kind)
    end
    local globals=store(io,{id="global"})
    local globalValue={schema=1,values={["privacy.profile"]="future-private-profile",["route.objective"]="balanced"},nested={schema=2}}
    local app=App.new(bridge,storage,{globalStore=globals,global=globalValue.values,
        globalRecovery={value=globalValue,status={readOnly=true,state="future",raw=assert(Json.encode(globalValue))}}})
    settle(app)
    equal(app.settings["route.objective"],"shortest"); equal(#app.waypoints,0); equal(#app.library,0); equal(app.plan,nil); equal(app.execution,nil)
    equal(bridge.requestedProfiles[#bridge.requestedProfiles],"default")
    rejected(app,{type="setSetting",key="privacy.profile",value="lost-change",scope="global"})
    equal(app.prefs.global["privacy.profile"],nil)
    rejected(app,{type="addWaypoint",name="Lost camp",point=point(4)}); equal(#app.waypoints,0)
    rejected(app,{type="createPlan",targets={{point=point(20)}}}); equal(app.plan,nil)
    local recovery=app:view().diagnostics.storageRecovery; equal(#recovery,7)
    for i=2,#recovery do assert(recovery[i-1].kind<recovery[i].kind,"Recovery metadata is ordered") end
    action(app,{type="export",kind="recovery",record="settings"})
    local exported=assert(Json.decode(app.exportText)); equal(exported.kind,"recovery"); equal(exported.payload.nested.schema,2)
    equal(table.concat(exported.originalText),assert(Json.encode(future.settings)))
    local saved,failure=app:_save("settings",{schema=1,values={}}); equal(saved,false); assert(failure:find("newer schema",1,true))
    app:shutdown()
end)

test("Deleting a waypoint during import preparation cannot resurrect its prepared copy",function()
    local state=world()
    action(state.app,{type="addWaypoint",name="Remove during import",point=point(500)})
    local id=state.app.waypoints[1].id
    action(state.app,{type="import",kind="waypoints",text=largeWaypointImport()}); settle(state.app)
    action(state.app,{type="import",kind="waypoints",apply=true,previewId=state.app.importPreview.id})
    local completed,result=finishPending(state.app,"import-stage")
    action(state.app,{type="deleteWaypoint",id=id})
    completed(result,nil)
    equal(#state.app.waypoints,0); equal(state.app.importPreview.status,"error"); equal(state.app._importStaging,nil)
    action(state.app,{type="import",cancel=true}); settle(state.app)
    equal(Catalog.resolve(state.app.catalog,id),nil)
end)

test("Unknown manual vehicle scripts reject synchronous and asynchronous route import before activation",function()
    local state=withRoads(world()); createPlan(state)
    local id=state.app.plan.id; local value=copy(state.app.plan)
    value.vehicleProfile={preference="manual"}; value.settings["vehicle.manualProfile"]="Missing.Script"
    rejected(state.app,{type="import",kind="plan",text=assert(Json.encode({schema=1,plan=value}))})
    equal(state.app.plan.id,id); equal(state.app._importStaging,nil)
    value.stops[1].note=string.rep("n",8192); value.stops[2].note=string.rep("n",8192)
    action(state.app,{type="import",kind="plan",text=assert(Json.encode({schema=1,plan=value}))})
    equal(state.app.importPreview.status,"running"); settle(state.app)
    equal(state.app.importPreview.status,"error"); equal(state.app.plan.id,id); equal(state.app._importStaging,nil)
    state.bridge.vehicleProfile=function(_,script) return {definition=script} end
    action(state.app,{type="import",kind="plan",text=assert(Json.encode({schema=1,plan=value}))}); settle(state.app)
    equal(state.app.importPreview.status,"ready")
    state.bridge.vehicleProfile=function() return nil end
    rejected(state.app,{type="import",kind="plan",apply=true,previewId=state.app.importPreview.id})
    equal(state.app.plan.id,id)
end)

test("Private snapshots are budgeted and stale edits or forgetting cannot republish old rows",function()
    local state=world(); local before=state.app.partitions.private
    action(state.app,{type="addWaypoint",name="Snapshot original",note=string.rep("n",4096),point=point(25)})
    local id=state.app.waypoints[1].id; local job
    for _,entry in ipairs(state.app.scheduler.jobs) do if entry.job.key=="private-snapshot" then job=entry.job end end
    assert(job and not job.step(1).done,"A private snapshot must yield before copying the whole record")
    equal(state.app.partitions.private,before,"A pending copy preserves the immutable ready partition")
    local completed,result=finishPending(state.app,"private-snapshot")
    action(state.app,{type="editWaypoint",id=id,name="Snapshot current",point=point(30)})
    completed(result,nil); equal(state.app.partitions.private,before)
    settle(state.app)
    equal(Catalog.resolve(state.app.catalog,id).name,"Snapshot current"); equal(state.app.partitions.private.records[1].point.x,30)
    action(state.app,{type="editWaypoint",id=id,name="Must not return",point=point(35)})
    completed,result=finishPending(state.app,"private-snapshot")
    rejected(state.app,{type="import",kind="plan",text='{"schema":2,"future":"private import"}'})
    assert(state.app.recovery["import:plan"])
    action(state.app,{type="forgetProfile",confirm=true}); completed(result,nil); settle(state.app)
    equal(Catalog.resolve(state.app.catalog,id),nil); equal(#state.app.partitions.private.records,0)
    equal(state.app.recovery["import:plan"],nil)
end)

test("Immutable graph content signatures repeat across Apps and change with construction inputs",function()
    local first=withRoads(world()); local second=withRoads(world())
    local signature=first.app.graph.settings.contentSignature
    assert(type(signature)=="string" and signature:find("immutable-roads-",1,true)==1)
    equal(second.app.graph.settings.contentSignature,signature)
    local before=assert(Json.encode(first.app.roads)); local graph=first.app.graph
    first.app:buildGraph(); settle(first.app)
    equal(first.app.graph,graph); equal(first.app.graph.settings.contentSignature,signature)
    action(first.app,{type="setSetting",key="route.inferConnectivity",value=true,scope="session"}); settle(first.app)
    assert(first.app.graph.settings.contentSignature~=signature)
    equal(assert(Json.encode(first.app.roads)),before,"Graph construction cannot mutate owned source snapshots")
    action(first.app,{type="setSetting",key="map.reveal",value="full",scope="session"}); settle(first.app)
    graph=first.app.graph; first.app:buildGraph(); settle(first.app)
    equal(first.app.graph,graph,"Full reveal can reuse the same owned source snapshot")
end)

test("Cross-map loads require every target approach origin and road anchor to be reviewed before replacing a trip",function()
    local state=withRoads(world()); createPlan(state)
    action(state.app,{type="savePlan",name="Current route"}); settle(state.app)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app); action(state.app,{type="pauseTrip"})
    local oldPlan,oldTrip=state.app.plan,state.app.execution
    local template=copy(oldPlan); template.id="foreign-template"; template.scope={id="other-world",maps="other-map",rules="other-rules"}
    template.origin={mode="fixed",point={x=0,y=0,z=0,mapId="other-map"}}; template.stops={copy(template.stops[1])}
    template.stops[1].target.mapId="other-map"; template.stops[1].approach={x=20,y=0,z=0,mapId="other-map"}
    template.roads={{id="retained-section",mode="must",direction="forward",fromStopId="origin",toStopId=template.stops[1].id,
        anchor={mapSignature="other-map",entry={x=5,y=0,z=0,mapId="other-map"},exit={x=15,y=0,z=0,mapId="other-map"}}}}
    state.app.library[#state.app.library+1]=template
    action(state.app,{type="loadPlan",planId=template.id}); local first=state.app.preview.id
    equal(state.app.preview.status,"needs_review"); equal(#state.app.preview.coordinateIssues,4)
    rejected(state.app,{type="applyPreview",previewId=first}); equal(state.app.plan,oldPlan); equal(state.app.execution,oldTrip)
    while #state.app.preview.coordinateIssues>0 do
        local preview=state.app.preview; local issue=preview.coordinateIssues[1]
        local request={type="resolvePreviewCoordinate",previewId=preview.id,issueIndex=1}
        if issue.kind=="roadAnchor" then request.anchor={mapSignature="fixture-map",entry=point(5),exit=point(15)}
        else request.point=point(issue.kind=="origin" and 0 or 20) end
        action(state.app,request); equal(state.app.plan,oldPlan); equal(state.app.execution,oldTrip)
    end
    local preview=settle(state.app).preview
    equal(preview.status,"ready"); equal(preview.calculation.distanceTiles,20)
    equal(preview.plan.roads[1].id,"retained-section"); equal(preview.plan.roads[1].mode,"must"); equal(preview.plan.roads[1].direction,"forward")
    rejected(state.app,{type="resolvePreviewCoordinate",previewId=first,issueIndex=1,point=point(20)})
    action(state.app,{type="applyPreview",previewId=preview.id})
    equal(state.app.plan.id,template.id); equal(state.app.plan.scope.id,state.app.scope.id); equal(state.app.execution,nil)
    equal(state.app:view().plan.dirty,true,"An explicitly resolved template is unsaved working intent")
    equal(template.stops[1].target.mapId,"other-map"); equal(template.scope.id,"other-world")
end)

test("Missing imported map identity stays unresolved while another world's same frame remains reusable",function()
    local state=withRoads(world()); createPlan(state)
    action(state.app,{type="savePlan",name="Original"}); settle(state.app)
    local template=copy(state.app.plan); template.id="same-frame"; template.scope.id="another-world"
    state.app.library[#state.app.library+1]=template
    action(state.app,{type="loadPlan",planId=template.id}); local preview=settle(state.app).preview
    equal(preview.status,"ready"); equal(#preview.coordinateIssues,0); equal(preview.calculation.distanceTiles,80)
    action(state.app,{type="cancelPreview",previewId=preview.id})
    template.scope.maps="foreign-map"; template.stops[1].target.mapId=nil
    action(state.app,{type="loadPlan",planId=template.id}); equal(state.app.preview.status,"needs_review")
    equal(#state.app.preview.coordinateIssues,1); equal(state.app.preview.coordinateIssues[1].stopId,template.stops[1].id)
    equal(state.app.preview.plan.stops[1].target.mapId,nil)
end)

test("A loaded plan with repeated stop and road IDs cannot borrow another execution's progress",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="editPlan",edit={type="addRoad",road={id="road-1",mode="must",direction="forward",fromStopId="origin",toStopId=plan.stops[1].id,
        anchor={entry=point(5),exit=point(15)}}}}); settle(state.app)
    action(state.app,{type="savePlan",name="Original"}); settle(state.app)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app); action(state.app,{type="pauseTrip"})
    action(state.app,{type="skipStop",stopId=plan.stops[1].id})
    state.app.execution.roadProgress["road-1"]={satisfied=true,progress=1}
    local template=copy(state.app.plan); template.id="different-plan"; state.app.library[#state.app.library+1]=template
    equal(state.app:context(template).execution,nil)
    action(state.app,{type="loadPlan",planId=template.id}); local preview=settle(state.app).preview
    equal(preview.status,"ready"); equal(preview.calculation.distanceTiles,80); equal(#preview.calculation.legs,2)
    equal(preview.calculation.obligations[1].id,"road-1"); equal(preview.calculation.obligations[1].mode,"must")
    equal(state.app.execution.planId,plan.id); assert(state.app.execution.skipped[plan.stops[1].id])
end)

test("Load preview rejects current vehicle infeasibility without replacing valid planning or trip state",function()
    local state=withRoads(world()); createPlan(state)
    action(state.app,{type="savePlan",name="Narrow road"}); settle(state.app)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app); action(state.app,{type="pauseTrip"})
    local plan,trip=state.app.plan,state.app.execution
    state.bridge.vehicle={id="oversize",definition="oversize",minWidth=20}
    action(state.app,{type="loadPlan",planId=plan.id}); local preview=settle(state.app).preview
    equal(preview.status,"conflict"); equal(preview.calculation.feasible,false)
    rejected(state.app,{type="applyPreview",previewId=preview.id}); equal(state.app.plan,plan); equal(state.app.execution,trip)
end)

test("Plan import keeps its prior trip until a compatible feasibility preview is applied",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app); action(state.app,{type="pauseTrip"})
    local trip=state.app.execution
    local imported=copy(state.app.plan); imported.scope={id="foreign",maps="foreign-map",rules="foreign-rules"}; imported.stops={copy(imported.stops[1])}
    imported.stops[1].target.mapId=nil
    action(state.app,{type="import",kind="plan",text=assert(Json.encode({schema=1,kind="plan",plan=imported,execution={id="foreign-trip"}}))})
    action(state.app,{type="import",kind="plan",apply=true})
    equal(state.app.plan.id,plan.id); equal(state.app.execution,trip); equal(state.app.preview.status,"needs_review")
    action(state.app,{type="resolvePreviewCoordinate",previewId=state.app.preview.id,issueIndex=1,point=point(20)})
    local preview=settle(state.app).preview; equal(preview.status,"ready")
    action(state.app,{type="applyPreview",previewId=preview.id}); equal(state.app.execution,nil); assert(state.app.plan.id~=plan.id)
    equal(state.app.planDirty,true,"An imported draft remains unsaved until the player saves it")
end)

test("Changed-trip review preserves unchanged visits and archives completion for a changed target",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app)
    action(state.app,{type="skipStop",stopId=plan.stops[1].id}); action(state.app,{type="completeObjective",stopId=plan.stops[1].id})
    action(state.app,{type="skipStop",stopId=plan.stops[2].id}); action(state.app,{type="completeObjective",stopId=plan.stops[2].id})
    action(state.app,{type="pauseTrip"})
    local tripId=state.app.execution.id
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[2].id,changes={target=point(90)}}}); settle(state.app)
    rejected(state.app,{type="resumeTrip"}); equal(state.app.execution.id,tripId)
    action(state.app,{type="reviewResume"}); local preview=settle(state.app).preview
    equal(preview.kind,"resume"); equal(preview.status,"ready"); equal(#preview.reconciliation.preservedStops,1); equal(#preview.reconciliation.resetStops,1)
    equal(preview.reconciliation.archivedObjectives,1); assert(state.app.execution.skipped[plan.stops[2].id])
    action(state.app,{type="applyPreview",previewId=preview.id})
    equal(state.app.execution.status,"paused"); equal(state.app.execution.id,tripId); assert(state.app.execution.skipped[plan.stops[1].id])
    equal(state.app.execution.skipped[plan.stops[2].id],nil); equal(state.app.execution.objectives[plan.stops[2].id],nil)
    equal(state.app.execution.objectiveHistory[1].stopId,plan.stops[2].id); equal(state.app.execution.objectiveHistory[1].intent.target.x,80)
    state.bridge.position=point(40); action(state.app,{type="resumeTrip"}); settle(state.app)
    equal(state.app.execution.id,tripId); equal(state.app.calculation.resolvedOrigin.x,40); equal(state.app.calculation.distanceTiles,50)
end)

test("Execution snapshots exclude derived graphs and resume from a different current position",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app)
    action(state.app,{type="skipStop",stopId=plan.stops[1].id}); action(state.app,{type="pauseTrip"})
    state.app.execution.activeSeconds=123; state.app.execution.startedGameHours=10
    state.app.execution.matchNetwork.graphOnlySentinel=function() error("Derived graph must not be serialized") end
    flush(state)
    local persisted=assert(state.storage:load("execution")).execution
    equal(persisted.routeIndex,nil); equal(persisted.matchNetwork,nil); equal(persisted.lastSample,nil); equal(persisted.match,nil)
    equal(persisted.intent.stops[plan.stops[1].id].target.x,20); equal(persisted.activeSeconds,123)
    action(state.app,{type="export",kind="plan",includeExecution=true,redaction={profile=false}})
    local exported=assert(Json.decode(state.app.exportText)); equal(exported.execution.matchNetwork,nil); equal(exported.execution.routeIndex,nil)
    local bridge=bridgeFixture(); bridge.position=point(40)
    local restored=withRoads(world({io=state.io,bridge=bridge})); action(restored.app,{type="resumeTrip"}); settle(restored.app)
    equal(restored.app.execution.id,persisted.id); assert(restored.app.execution.activeSeconds>=123)
    equal(restored.app.calculation.resolvedOrigin.x,40); equal(restored.app.calculation.distanceTiles,40)
end)

test("Changed rules and worlds cannot revive trip progress through review or resume",function()
    local state=withRoads(world()); createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app); action(state.app,{type="pauseTrip"})
    state.app.scope.rules="changed-rules"
    equal(state.app:context().execution,nil); rejected(state.app,{type="reviewResume"}); rejected(state.app,{type="resumeTrip"})
    state.app.scope.rules="fixture-rules"; state.app.scope.id="another-world"
    equal(state.app:context().execution,nil); rejected(state.app,{type="reviewResume"}); rejected(state.app,{type="resumeTrip"})
end)

test("A first loaded route can be reviewed and edited without an existing draft",function()
    local sourceState=withRoads(world()); createPlan(sourceState)
    local template=copy(sourceState.app.plan); template.id="first-template"
    local state=withRoads(world()); state.app.library={template}
    action(state.app,{type="loadPlan",planId=template.id}); local preview=settle(state.app).preview
    equal(state.app.plan,nil); equal(preview.status,"ready")
    action(state.app,{type="previewEdit",previewId=preview.id,edit={type="updateStop",stopId=template.stops[1].id,changes={note="Reviewed before first load"}}})
    preview=settle(state.app).preview; equal(preview.kind,"load"); equal(preview.status,"ready"); equal(state.app.plan,nil)
    action(state.app,{type="applyPreview",previewId=preview.id})
    equal(state.app.plan.id,template.id); equal(state.app.plan.stops[1].note,"Reviewed before first load"); equal(state.app.execution,nil)
end)

test("A changed-trip review cannot overwrite progress made after its preview",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app); action(state.app,{type="pauseTrip"})
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[2].id,changes={target=point(90)}}}); settle(state.app)
    action(state.app,{type="reviewResume"}); local preview=settle(state.app).preview; equal(preview.status,"ready")
    action(state.app,{type="skipStop",stopId=plan.stops[1].id})
    rejected(state.app,{type="applyPreview",previewId=preview.id})
    assert(state.app.execution.skipped[plan.stops[1].id]); equal(state.app.execution.planRevision,plan.revision)
end)

test("Fixed-origin round-trip intent keeps the actual trip origin through start and reconnect",function()
    local state=withRoads(world())
    action(state.app,{type="createPlan",ids={"place:clinic"},origin={mode="fixed",point=point(0)},returnToOrigin=true}); settle(state.app)
    equal(state.app.calculation.distanceTiles,160,"The reusable fixed-origin plan travels from zero to eighty and back")
    state.bridge.position=point(40)
    action(state.app,{type="startTrip",mode="new"}); settle(state.app)
    equal(state.app.execution.tripOrigin.x,40); equal(state.app.execution.intent.stops["return-origin"].target.x,40)
    equal(state.app.calculation.distanceTiles,80,"The actual trip travels from forty to eighty and back to forty")
    action(state.app,{type="pauseTrip"}); flush(state)
    local bridge=bridgeFixture(); bridge.position=point(60)
    local restored=withRoads(world({io=state.io,bridge=bridge})); action(restored.app,{type="resumeTrip"}); settle(restored.app)
    equal(restored.app.execution.tripOrigin.x,40); equal(restored.app.calculation.resolvedOrigin.x,60)
    equal(restored.app.calculation.distanceTiles,60,"Resume travels twenty tiles to the destination and forty back to the trip origin")
    equal(restored.app.plan.origin.point.x,0,"Trip movement does not rewrite the reusable fixed-origin plan")
end)

test("Imported working drafts retain dirty state and load protection through ordinary shutdown and restore",function()
    local state=withRoads(world()); local original=createPlan(state)
    action(state.app,{type="savePlan",name="Named original"}); settle(state.app)
    local named=assert(Json.encode(state.app.library))
    local imported=copy(state.app.plan); imported.name="Imported working route"; imported.stops[1].note="Unsaved imported intent"
    action(state.app,{type="import",kind="plan",text=assert(Json.encode({schema=1,kind="plan",plan=imported}))})
    action(state.app,{type="import",kind="plan",apply=true}); local preview=settle(state.app).preview
    action(state.app,{type="applyPreview",previewId=preview.id}); local workingId=state.app.plan.id
    equal(state.app:view().plan.dirty,true); state.app:shutdown()
    equal(assert(state.storage:load("draft")).dirty,true)
    local restored=withRoads(world({io=state.io})); equal(restored.app:view().plan.dirty,true); equal(restored.app.plan.id,workingId)
    equal(restored.app.plan.stops[1].note,"Unsaved imported intent"); equal(assert(Json.encode(restored.app.library)),named)
    rejected(restored.app,{type="loadPlan",planId=original.id})
    action(restored.app,{type="loadPlan",planId=original.id,discardDraft=true}); settle(restored.app)
    action(restored.app,{type="cancelPreview",previewId=restored.app.preview.id})
    equal(restored.app:view().plan.dirty,true); equal(restored.app.plan.id,workingId)
    restored.app:shutdown()
    local again=world({io=state.io}); equal(again.app:view().plan.dirty,true); rejected(again.app,{type="loadPlan",planId=original.id})
end)

test("Undo and redo preserve clean saved intent and keep replaced named revisions unchanged",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Named route"}); settle(state.app)
    equal(state.app:view().plan.dirty,false)
    action(state.app,{type="previewEdit",edit={type="updateStop",stopId=plan.stops[1].id,changes={note="Cancelled edit"}}}); settle(state.app)
    action(state.app,{type="cancelPreview",previewId=state.app.preview.id}); equal(state.app:view().plan.dirty,false)
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[1].id,changes={note="Saved next revision"}}}); settle(state.app)
    action(state.app,{type="undo"}); settle(state.app); equal(state.app:view().plan.dirty,false)
    action(state.app,{type="redo"}); settle(state.app); equal(state.app:view().plan.dirty,true)
    action(state.app,{type="savePlan",name="Named route"}); settle(state.app)
    local named=assert(Json.encode(state.app.library)); equal(state.app:view().plan.dirty,false)
    action(state.app,{type="undo"}); settle(state.app)
    equal(state.app:view().plan.dirty,true,"An older revision is unsaved after the named route was replaced")
    equal(assert(Json.encode(state.app.library)),named)
    action(state.app,{type="redo"}); settle(state.app); equal(state.app:view().plan.dirty,false)
    state.app:shutdown(); equal(assert(state.storage:load("draft")).dirty,false)
    local restored=withRoads(world({io=state.io})); equal(restored.app:view().plan.dirty,false)
    action(restored.app,{type="loadPlan",planId=plan.id}); settle(restored.app)
    equal(restored.app:view().plan.dirty,false)
end)

test("Explicitly edited load candidates remain dirty while their named source remains unchanged",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Named route"}); settle(state.app)
    local named=assert(Json.encode(state.app.library))
    action(state.app,{type="loadPlan",planId=plan.id}); local preview=settle(state.app).preview
    action(state.app,{type="previewEdit",previewId=preview.id,edit={type="updateStop",stopId=plan.stops[1].id,changes={note="Candidate-only change"}}})
    preview=settle(state.app).preview; equal(preview.edited,true); equal(state.app:view().plan.dirty,false)
    action(state.app,{type="calculate",previewId=preview.id}); preview=settle(state.app).preview; equal(preview.edited,true)
    action(state.app,{type="applyPreview",previewId=preview.id}); equal(state.app:view().plan.dirty,true)
    equal(assert(Json.encode(state.app.library)),named); state.app:shutdown()
    local restored=world({io=state.io}); equal(restored.app:view().plan.dirty,true)
    rejected(restored.app,{type="loadPlan",planId=plan.id}); equal(restored.app.plan.stops[1].note,"Candidate-only change")
end)

test("Applying different current preferences to a named load creates an unsaved working draft",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Named preferences"}); settle(state.app)
    action(state.app,{type="setSetting",scope="session",key="route.turnPenalty",value=10})
    action(state.app,{type="loadPlan",planId=plan.id,settings="current"}); local preview=settle(state.app).preview
    equal(preview.edited,true); action(state.app,{type="applyPreview",previewId=preview.id})
    equal(state.app:view().plan.dirty,true); equal(state.app.library[1].settings.turnPenaltyCost,0)
    state.app:shutdown(); local restored=world({io=state.io}); equal(restored.app:view().plan.dirty,true)
    rejected(restored.app,{type="loadPlan",planId=plan.id})
end)

test("Legacy drafts are clean only when all named intent revision and metadata match",function()
    local state=withRoads(world()); createPlan(state)
    action(state.app,{type="savePlan",name="Legacy named route"}); settle(state.app); state.app:shutdown()
    local original=assert(state.storage:load("draft")).plan
    local cases={{plan=copy(original),dirty=false},{plan=copy(original),dirty=true}}
    cases[2].plan.notes="Different metadata without a revision change"
    cases[3]={plan=copy(original),dirty=true}; cases[3].plan.revision=original.revision+1
    cases[4]={plan=copy(original),dirty=true}; cases[4].plan.id="unmatched-working-route"
    for _,case in ipairs(cases) do
        local io=fixtureIO(); io.files=copy(state.io.files)
        local bridge=bridgeFixture(); local storage=store(io,bridge:scope())
        local job=storage:saveJob("draft",{schema=1,plan=case.plan}); local complete
        for _=1,10000 do local result=job.step(128); if result.done then assert(not result.error,result.error); complete=true; break end end
        assert(complete,"The legacy fixture record must reach public storage")
        local restored=world({io=io,bridge=bridge})
        equal(restored.app:view().plan.dirty,case.dirty)
        if case.dirty then rejected(restored.app,{type="loadPlan",planId=original.id}) end
        equal(assert(Json.encode(restored.app.library)),assert(Json.encode(state.app.library)))
    end
end)

test("The real replacement UI consumes restored dirty state and keeps Save Discard and Cancel distinct",function()
    local state=withRoads(world()); local plan=createPlan(state)
    action(state.app,{type="savePlan",name="Named original"}); settle(state.app)
    action(state.app,{type="editPlan",edit={type="updateStop",stopId=plan.stops[1].id,changes={note="Working edit before Quit"}}}); settle(state.app)
    state.app:shutdown(); local restored=withRoads(world({io=state.io}))
    equal(restored.app:view().plan.dirty,true); rejected(restored.app,{type="loadPlan",planId=plan.id})
    local classes={}
    ISPanelJoypad={derive=function(self,name) local class=setmetatable({},{__index=self}); classes[name]=class; return class end}
    getTextOrNull=function() return nil end
    UIFont={Small=1,Medium=2,Large=3}; Keyboard={KEY_TAB=1,KEY_RETURN=2,KEY_UP=3,KEY_DOWN=4}
    getTimestampMs=function() return 0 end
    getTextManager=function() return {MeasureStringX=function(_,_,text) return #text*7 end,getFontHeight=function() return 16 end} end
    local priorRequire=require
    require=function(name) if name:sub(1,5)=="ISUI/" then return true end; return priorRequire(name) end
    local loaded,reason=pcall(function() require "KnoxAtlas/UI" end)
    require=priorRequire; assert(loaded,reason)
    local work=setmetatable({app=restored.app},{__index=classes.KnoxAtlasWorkspace})
    work.form=function(self,title,fields,actions) self.dialog={title=title,fields=fields,actions=actions}; return {} end
    local continued=false
    local function open() continued=false; work:replaceDraft(function() continued=true; return true end) end
    local function choose(name)
        for _,button in ipairs(work.dialog.actions) do if button.label==name then return button.run({name="Recovered working route"}) end end
        error("Missing replacement choice "..name)
    end
    open(); equal(work.dialog.title,"Unsaved route changes"); equal(continued,false); equal(#work.dialog.actions,3)
    choose("Cancel"); equal(continued,false); equal(restored.app:view().plan.dirty,true)
    open(); choose("Discard and continue"); equal(continued,true); equal(restored.app:view().plan.dirty,true)
    open(); choose("Save and continue"); equal(continued,true); equal(restored.app:view().plan.dirty,false)
    equal(restored.app.library[1].stops[1].note,"Working edit before Quit")
end)

test("source policy edits refuse invalid configuration without changing active or private data",function()
    local r=entity("reference:north","Northern source");r.properties.regionId="north"
    local bridge=bridgeFixture();installSource(bridge,"KnoxAtlas","pz_base_42_21",{r})
    local state=world({bridge=bridge})
    action(state.app,{type="addWaypoint",name="Private retained",point=point(6)});settle(state.app)
    local active=state.app.packPartitions.pz_base_42_21
    for _,bad in ipairs({{regions="north"},{regions={"north","north"}},{fieldPrecedence={definition="authoritative"}},
        {fieldPrecedence={invented="preferred"}},{domains={3}},{intervalHours=-1},{policy="daily"},{enabled="yes"}}) do
        bad.type="setSource";bad.sourceId="pz_base_42_21"
        rejected(state.app,bad)
        equal(state.app.packPartitions.pz_base_42_21,active)
        equal(state.app.sourceConfig.pz_base_42_21,nil)
    end
    action(state.app,{type="setSource",sourceId="pz_base_42_21",regions={"north"},fieldPrecedence={labels="preferred"}})
    equal(Catalog.resolve(state.app.catalog,r.id),nil,"Changed public policy hides old contributions immediately")
    settle(state.app)
    equal(source(state.app:view(),"pz_base_42_21").knownRegions[1],"north")
    assert(Catalog.resolve(state.app.catalog,r.id));equal(#state.app.waypoints,1)
    action(state.app,{type="setSource",sourceId="pz_base_42_21",regions={}});settle(state.app)
    equal(Catalog.resolve(state.app.catalog,r.id),nil);equal(#state.app.packCache.pz_base_42_21.records,1)
    action(state.app,{type="setSource",sourceId="pz_base_42_21",allRegions=true});settle(state.app)
    assert(Catalog.resolve(state.app.catalog,r.id));equal(#state.app.waypoints,1)
    flush(state)
    local restored=world({bridge=bridgeFixture(),io=state.io})
    equal(restored.app.sourceConfig.pz_base_42_21.fieldPrecedence.labels,"preferred")
    equal(restored.app.sourceConfig.pz_base_42_21.regions,nil);equal(#restored.app.waypoints,1)
end)

test("Native interior targets retain editable approaches instead of snapping through their walls",function()
    for _,kind in ipairs({"building","room"}) do
        local record=entity("native:"..kind,"Native "..kind,60,"placement")
        record.kind=kind
        record.claims[1].point=point(60,12)
        record.claims[1].point.z=kind=="room" and 2 or 0
        record.properties={category=kind,approachRequired=true,approachStatus="requires_review",
            requiresReview=true,approachReason="Static metadata does not establish access."}
        local state=withRoads(world({records={record}}))
        action(state.app,{type="createPlan",ids={record.id},origin={mode="current"}})
        local view=settle(state.app)
        local stop=view.plan.stops[1]
        equal(stop.target.x,60);equal(stop.target.y,12);equal(stop.target.z,record.claims[1].point.z)
        equal(stop.approach,nil);equal(stop.approachRequired,true);equal(stop.approachReason,record.properties.approachReason)
        equal(view.plan.calculation.feasible,false,"static interior targets need an explicit reviewed approach")
        local conflict=view.plan.calculation.conflicts[1]
        equal(conflict.code,"approach_required");equal(conflict.stopId,stop.id)
        action(state.app,{type="editPlan",edit={type="updateStop",stopId=stop.id,changes={approach=point(55)}}})
        view=settle(state.app)
        equal(view.plan.calculation.feasible,true,"the existing public row edit resolves the approach")
        assert(math.abs(view.plan.calculation.distanceTiles-55)<0.000001,"the independent straight road is 55 tiles from the origin")
        equal(view.plan.stops[1].target.y,12);equal(view.plan.stops[1].target.z,record.claims[1].point.z)
        equal(view.plan.stops[1].approach.x,55);equal(view.plan.stops[1].approach.y,0);equal(view.plan.stops[1].approach.z,0)
        action(state.app,{type="editPlan",edit={type="updateStop",stopId=stop.id,clearApproach=true}})
        view=settle(state.app)
        equal(view.plan.calculation.feasible,false);equal(view.plan.calculation.conflicts[1].code,"approach_required")
        state.app:shutdown()
    end
end)

test("Explicit target DTOs inherit native interior requirements from retained identities",function()
    local record=entity("building:01234567:901","Native building",60,"placement")
    record.kind="building";record.claims[1].point=point(60,12)
    record.properties={approachRequired=true,approachReason="Static placement has no verified approach."}
    local state=withRoads(world({records={record}}))
    action(state.app,{type="createPlan",targets={{id=record.id,target=point(60,12),approachRequired=false}}})
    local view=settle(state.app)
    equal(view.plan.stops[1].approachRequired,true);equal(view.plan.calculation.feasible,false)
    equal(view.plan.calculation.conflicts[1].code,"approach_required")
    action(state.app,{type="createPlan",targets={{id=record.id,target=point(60,12),approach=point(55)}}})
    view=settle(state.app)
    equal(view.plan.stops[1].approachReviewed,true);equal(view.plan.calculation.feasible,true)
    equal(view.plan.stops[1].target.y,12)
    action(state.app,{type="createPlan",targets={{id="waypoint:authored-outdoors",target=point(60)}}})
    equal(settle(state.app).plan.calculation.feasible,true)
    state.app:shutdown()
end)

test("Joined location routing preserves the native source identity across publication",function()
    local item=entity("item:JoinedTool","Joined tool",nil,"definition")
    local room=entity("room:01234567:902","Native source room",60,"placement")
    room.kind="room";room.claims[1].point=point(60,12)
    room.properties={approachRequired=true,approachReason="Native room approach needs review."}
    local bridge=bridgeFixture({item,room})
    function bridge:catalogJob()
        return completedJob("joined-catalog",{sourceId="local_game",signature="joined-"..self.mapRevision,
            manifest={providerId="local_game",lineageId="joined-native",sourceClass="local",enabled=true},records=copy(self.records),
            relations={{id="tool-room",from=item.id,to=room.id,kind="possible_source"}},coverage={state="fixture"}})
    end
    local state=withRoads(world({bridge=bridge}))
    action(state.app,{type="query",text="Joined tool"});settle(state.app)
    action(state.app,{type="select",ids={item.id}});settle(state.app)
    equal(Candidates.at(preparedRow(state.app,item.id).locationCandidates,1).locationId,room.id)
    bridge.records[2].kind="place";bridge.records[2].properties={category="outdoor"}
    bridge.records[2].claims[1].point=point(80)
    bridge.mapRevision=1;action(state.app,{type="rebuildLocal"});settle(state.app)
    equal(Catalog.resolve(state.app.catalog,room.id).kind,"place");equal(Catalog.resolve(state.app.catalog,room.id).claims[1].point.x,80)
    action(state.app,{type="createPlan",targets={{id=item.id,locationId=room.id,target=point(60,12),approachRequired=false}}})
    local view=settle(state.app)
    equal(view.plan.stops[1].targetId,item.id);equal(view.plan.stops[1].locationId,room.id)
    equal(view.plan.stops[1].target.x,60);equal(view.plan.stops[1].target.y,12)
    equal(view.plan.stops[1].approachRequired,true);equal(view.plan.calculation.feasible,false)
    equal(view.plan.calculation.conflicts[1].code,"approach_required")
    rejected(state.app,{type="createPlan",targets={{id=item.id,locationId="room:missing",target=point(60,12)}}})
    state.app:shutdown()
end)


test("Progressive query completion recounts selected matches beyond its first published rows",function()
    local records={}
    for index=1,125 do records[index]=entity("place:"..index,"Place "..index,index,"placement") end
    local state=world({records=records})
    action(state.app,{type="select",ids={"place:125"}})
    equal(state.app:view().selection.hiddenCount,0)
    action(state.app,{type="query",text='kind = "place"'})
    local sawPending=false
    for _=1,10000 do
        state.app:tick()
        local view=state.app:view()
        if view.results.pending then
            sawPending=true
            equal(view.selection.hiddenCountPending,true,"membership is incomplete while matching runs")
        end
        if not state.app.searchPending then break end
    end
    assert(sawPending,"fixture must publish matching progress before completion")
    local view=settle(state.app)
    equal(view.results.total,125,"independent corpus has125places")
    equal(view.selection.count,1)
    equal(view.selection.hiddenCountPending,false)
    equal(view.selection.hiddenCount,0,"the selected125thplace matches regardless of page")
    action(state.app,{type="query",text='name = "Absent"'});settle(state.app)
    equal(state.app:view().selection.hiddenCount,1)
    action(state.app,{type="query",text='kind = "place"'});settle(state.app)
    equal(state.app:view().selection.hiddenCount,0)
end)

test("Large selections wait for matching before counting hidden members",function()
    local records={}
    for index=1,205 do records[index]=entity("place:"..index,"Place "..index,index,"placement") end
    local state=world({records=records})
    action(state.app,{type="query",text='kind = "place"'});settle(state.app)
    action(state.app,{type="selectAll"});settle(state.app)
    equal(state.app:view().selection.count,205)
    action(state.app,{type="query",text='name = "Absent"'});settle(state.app)
    equal(state.app:view().selection.hiddenCount,205)
    action(state.app,{type="query",text='kind = "place"'})
    equal(state.app:view().selection.hiddenCountPending,true)
    local view=settle(state.app)
    equal(view.results.total,205)
    equal(view.selection.count,205)
    equal(view.selection.hiddenCountPending,false)
    equal(view.selection.hiddenCount,0)
end)

test("Held source versions defer refresh and clearing reuses identical native content",function()
    local bridge=bridgeFixture({entity("place:one","One",10,"placement"),entity("place:two","Two",20,"placement")})
    bridge.contentRevision=0;bridge.catalogReads=0
    function bridge:catalogJob()
        self.catalogReads=self.catalogReads+1
        return completedJob("local-catalog",{sourceId="local_game",signature="content-"..self.contentRevision,
            manifest={providerId="local_game",lineageId="fixture-native-data",sourceClass="local",enabled=true},
            records=copy(self.records),relations={},coverage={state="fixture"}})
    end
    local state=world({bridge=bridge})
    action(state.app,{type="query",text="kind = place"});settle(state.app)
    action(state.app,{type="select",ids={"place:one"}})
    bridge.contentRevision=1;bridge.records[2].claims[1].point.x=25
    action(state.app,{type="rebuildLocal"});settle(state.app)
    action(state.app,{type="select",ids={"place:two"}})
    local reads=bridge.catalogReads
    local source=state.app.catalogLanes.public.ready._partitions.local_game
    rejected(state.app,{type="rebuildLocal"})
    equal(bridge.catalogReads,reads);equal(state.app:view().selection.count,2)
    equal(state.app:_selectedEntity("place:one").claims[1].point.x,10)
    equal(state.app:_selectedEntity("place:two").claims[1].point.x,25)
    action(state.app,{type="clearSelection"})
    action(state.app,{type="rebuildLocal"});settle(state.app)
    equal(bridge.catalogReads,reads+1);equal(state.app.catalogLanes.public.ready._partitions.local_game,source)
    equal(state.app:view().selection.count,0)
    state.app:shutdown()
end)

local function heavyLocationWorld(disjoint)
    local Native=require "KnoxAtlas/NativeLocations"
    local Scheduler=require "KnoxAtlas/Scheduler"
    local geometry=Native.builder("fixture-map","fixture-native",nil,10001)
    geometry.beginBuilding("building:fixture-map:1",0,0,30000,30)
    for index=1,10000 do
        local label=disjoint and "type:"..math.ceil(index/100) or "kitchen"
        geometry.addRoom("room:fixture-map:"..index,label,index*2,20,0,1)
    end
    geometry.endBuilding({"fixture"})
    local recordSource=Catalog.recordSource(geometry.finish("heavy-native-geometry"))
    local records,relations,ids,groups,byFrom={},{},{},{},{}
    for index=1,100 do
        local id="item:heavy:"..index
        local class="location_class:heavy:"..(disjoint and index or 1)
        ids[index]=id;records[#records+1]=entity(id,"Heavy definition "..index,nil,"definition")
        relations[#relations+1]={id=id..":class",from=id,to=class,kind="possible_source"}
    end
    for index=1,disjoint and 100 or 1 do
        local class="location_class:heavy:"..index
        local label=disjoint and "type:"..index or "kitchen"
        records[#records+1]={id=class,kind="location_class",name="Room selector",properties={selector="room_type",targetKind="room",roomType=label}}
        groups[index]={from=class,roomType=label,count=disjoint and 100 or 10000,prefix="fixture-class-room:"..index..":",
            applicability="matched",certainty="class_match_not_container_presence",conditions={}}
        byFrom[class]={index}
    end
    local bindings=Catalog.relationGroups({version=1,count=10000,nativeSourceId="local_game",nativeSignature="heavy-native-geometry",byFrom=byFrom,groups=groups})
    local bridge=bridgeFixture()
    bridge.telemetry=function() return nil end
    function bridge:catalogJob()
        return Scheduler.job("local-catalog",5,"heavy-native-fixture",function()
            return {sourceId="local_game",signature="heavy-native-fixture",manifest={sourceClass="local",lineageId="fixture-native"},
                recordSource=recordSource,records=records,relations=relations,relationGroups=bindings,
                coverage={state="complete",definitions="complete",locations="complete"}}
        end)
    end
    local io=fixtureIO()
    local app=App.new(bridge,store(io,bridge:scope()),{global={["library.autosaveSeconds"]=3600}})
    local function settled()
        for _=1,500000 do app:tick();if #app.scheduler.jobs==0 and not app.nativePending and not app.searchPending then return end end
        error("The native heavy fixture did not settle")
    end
    action(app,{type="query",text="kind = item"});settled()
    equal(app.results.total,100);equal(app.results.selectionComplete,true)
    action(app,{type="selectAll"});settled()
    local context=app:_selectedContext(ids[100])
    equal(context,require("KnoxAtlas/Query").context(app.results));equal(context._direct,nil)
    return app,ids,settled,context
end

test("Native heavy preflight prepares all one hundred selected definitions",function()
    local app,ids,settled=heavyLocationWorld(false)
    action(app,{type="prepareSelectionDetails",ids=ids,requestId="heavy-default-preflight"});settled()
    local details=app:view().selection.details
    equal(details.status,"ready");equal(details.preparedCount,100)
    for _,row in ipairs(details.rows) do
        equal(Candidates.count(row.locationCandidates),256);equal(row.locationCount,256)
        equal(row.locationsComplete,false);equal(row.requiresLocationChoice,true)
    end
    equal(app:view().selection.count,100)
    action(app,{type="clearSelection"});equal(app:view().selection.count,0)
    app:shutdown()
end)

test("Unresolved disjoint locations report a refinement error and allow retry",function()
    local app,ids,settled,context=heavyLocationWorld(true)
    local original=context._pageFactory
    context._pageFactory=function(page,requested,basic,visibility)
        local previous=context.options.maxLocationVisits
        context.options.maxLocationVisits=102
        local child=original(page,requested,basic,visibility)
        context.options.maxLocationVisits=previous
        return child
    end
    action(app,{type="prepareSelectionDetails",ids=ids,requestId="heavy-bounded-preflight"});settled()
    local details=app:view().selection.details
    equal(details.status,"error")
    assert(details.error:find("fewer",1,true) or details.error:find("individually",1,true))
    equal(app:view().selection.count,100)
    equal(app._preparedRows[ids[100]],nil)
    context._pageFactory=original
    action(app,{type="prepareSelectionDetails",ids={ids[100]},requestId="refined-one-result"});settled()
    local refined=app:view().selection.details
    equal(refined.status,"ready");equal(refined.preparedCount,1)
    equal(Candidates.count(refined.rows[1].locationCandidates),100)
    local first=Candidates.at(refined.rows[1].locationCandidates,1)
    equal(first.locationId,"room:fixture-map:9901");equal(first.point.x,9901);equal(first.point.y,10)
    action(app,{type="clearSelection"});equal(app:view().selection.count,0)
    app:shutdown()
end)

test("A bounded child query becomes a recoverable preparation refinement error",function()
    local Query=require "KnoxAtlas/Query"
    local state=world()
    action(state.app,{type="query",text="kind = item"});settle(state.app)
    action(state.app,{type="select",ids={"item:Tool.Tool"}})
    local context=state.app:_selectedContext("item:Tool.Tool")
    local original=context._pageFactory
    context._pageFactory=function(_,ids)
        return Query.searchJob(context._catalog,context.queryAst,context.scope,{selectionIds=ids,maxResults=100,maxOps=1})
    end
    action(state.app,{type="prepareSelectionDetails",ids={"item:Tool.Tool"},requestId="bounded-child-query"});settle(state.app)
    local details=state.app:view().selection.details
    equal(details.status,"error");assert(details.error:find("query limits",1,true) and details.error:find("fewer",1,true))
    equal(state.app:view().selection.count,1);equal(state.app.running,true)
    equal(state.app.settings["performance.maxOps"],1000);equal(state.app.settings["storage.ramMiB"],96)
    context._pageFactory=original
    state.app:shutdown()
end)

test("restored non-retainable and embedded cache entries receive a durable scrub checkpoint",function()
    local function completeCacheWrite(job)
        for _=1,100000 do
            local result=job.step(128)
            if result.done then assert(not result.error,result.error);return result.result end
        end
        error("restored cache seed exceeded bounded work")
    end
    local bytes
    if type(readFixture)=="function" then bytes=readFixture("manifest.json")
    else
        local file=assert(io.open(root.."/Contents/mods/KnoxAtlas/42/media/knoxatlas/manifest.json","rb"))
        bytes=file:read("*a");file:close()
    end
    local registry=assert(Json.decode(bytes))
    for _,provider in ipairs({"pkszth","pz_base_42_21"}) do
        local manifest
        for _,value in ipairs(registry.providers) do if value.providerId==provider then manifest=copy(value) end end
        assert(manifest);manifest.modId="KnoxAtlas"
        if provider=="pkszth" then manifest.cache.retentionAllowed=false end
        local publicIO=fixtureIO()
        local publicStore=store(publicIO,{id="restored-cache-scrub-"..provider})
        completeCacheWrite(publicStore:saveJob("public_packs",{schema=1,cache={[provider]={sourceId=provider,signature="restored",
            manifest=manifest,records={{id="reference:restored",kind="reference",name="Stored reference",properties={},claims={},domains={"references"}}},
            relations={},roads={},validated=true}},checks={}}))
        local writes=0
        local write=publicIO.api.write
        publicIO.api.write=function(path,text)
            if path:find("public_packs",1,true) then writes=writes+1 end
            return write(path,text)
        end
        local state=world({publicStore=publicStore})
        assert(writes>0,"a restored payload outside the retention policy must be scrubbed even without new provider data")
        equal(assert(publicStore:load("public_packs")).cache[provider],nil)
        local before=writes
        state.app:refreshSources("interval");settle(state.app)
        equal(writes,before,"completed restore cleanup must not restore unchanged interval rewrites")
        state.app:shutdown()
    end
end)

test("unchanged source checks preserve pending and failed durable writes without rewriting clean caches",function()
    local publicIO=fixtureIO()
    local publicStore=store(publicIO,{id="source-cache-change-signal"})
    local publicWrites,failWrites=0,false
    local write=publicIO.api.write
    publicIO.api.write=function(path,text)
        if path:find("public_packs",1,true) then
            publicWrites=publicWrites+1
            if failWrites then return nil,"injected cache write failure" end
        end
        return write(path,text)
    end
    local hold,firstWriter,holdEnabled=true,nil,false
    local save=publicStore.saveJob
    publicStore.saveJob=function(self,kind,value)
        local job=save(self,kind,value)
        if kind=="public_packs" and holdEnabled and not firstWriter then
            firstWriter=job
            local step=job.step
            job.step=function(...)
                if hold then return {done=false,progress=0} end
                return step(...)
            end
        end
        return job
    end
    local state=world({global={["providers.enabled"]=true},publicStore=publicStore})
    local function install(version)
        installPack(state,{{id="item:cache-signal",kind="item",name="Cache signal "..version,properties={}}},version)
    end
    local function sourcesReady()
        for _=1,2000 do if not state.app.sourceLoading then return end;state.app:tick() end
        error("source refresh did not complete while cache IO was held")
    end
    local key="persist:public:public_packs"
    install("one");action(state.app,{type="refreshSources"});settle(state.app)
    holdEnabled=true
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=true});sourcesReady()
    assert(firstWriter and state.app.persisting[key],"the first durable write must actually be pending")
    state.app:refreshSources("interval");sourcesReady()
    assert(state.app.persisting[key] and state.app.pendingSaves[key]==nil,
        "unchanged refresh neither cancels the first write nor schedules a duplicate")
    install("two");action(state.app,{type="refreshSources"});sourcesReady()
    local pending=assert(state.app.pendingSaves[key])
    equal(pending.value.cache.fixture_pack.manifest.datasetVersion,"two")
    state.app:refreshSources("interval");sourcesReady()
    equal(state.app.pendingSaves[key],pending,"unchanged refresh preserves the newer pending snapshot")
    hold=false;settle(state.app)
    local loaded=assert(publicStore:load("public_packs"))
    equal(loaded.cache.fixture_pack.manifest.datasetVersion,"two")
    local before=publicWrites
    state.app:refreshSources("interval");settle(state.app)
    equal(publicWrites,before,"a clean unchanged cache must perform no file writes")
    failWrites=true;install("three");action(state.app,{type="refreshSources"});settle(state.app)
    assert(state.app.failedSaves[key],"a failed durable write must remain dirty")
    equal(assert(publicStore:load("public_packs")).cache.fixture_pack.manifest.datasetVersion,"two")
    state.app:refreshSources("interval");settle(state.app)
    assert(state.app.failedSaves[key],"an unchanged refresh cannot mark a failed write clean")
    equal(state.app.failedSaves[key].value.cache.fixture_pack.manifest.datasetVersion,"three")
    failWrites=false;flush(state)
    equal(assert(publicStore:load("public_packs")).cache.fixture_pack.manifest.datasetVersion,"three")
    equal(state.app.failedSaves[key],nil)
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=false});settle(state.app);flush(state)
    equal(state.storage:load("sources").values.fixture_pack.enabled,false,"disabling persists its private preference")
    assert(publicStore:load("public_packs").cache.fixture_pack,"disabling retains permitted public data")
    local path="FixturePack/media/knoxatlas/manifest.json"
    local revoked=assert(Json.decode(state.bridge.files[path]));revoked.accessStatus="revoked"
    state.bridge.files[path]=assert(Json.encode(revoked))
    action(state.app,{type="refreshSources"});settle(state.app)
    equal(assert(publicStore:load("public_packs")).cache.fixture_pack,nil,"revocation persists cache removal")
    action(state.app,{type="saveQuery",name="Retained private query",text='id = "item:cache-signal"'});settle(state.app);flush(state)
    before=publicWrites
    action(state.app,{type="purgePublic"});settle(state.app)
    assert(publicWrites>before,"explicit purge still writes its empty checkpoint")
    equal(assert(publicStore:load("public_packs")).cache.fixture_pack,nil)
    equal(#state.app.searches,1,"public cache purge preserves the private saved query")
    equal(state.app.searches[1].name,"Retained private query")
    state.app:shutdown()
end)

local Tables=require "KnoxAtlas/Tables"

local function summaryPoint(x,z)
    return {x=x,y=20,z=z,mapId="fixture-map"}
end

local function summaryWorld()
    local Native=require "KnoxAtlas/NativeLocations"
    local Scheduler=require "KnoxAtlas/Scheduler"
    local bridge=bridgeFixture()
    bridge.contentRevision=1
    function bridge:catalogJob()
        local first=self.contentRevision==1 and 10.5 or 99
        local geometry=Native.builder("fixture-map","summary-native",nil,4)
        geometry.beginBuilding("building:fixture-map:1",0,0,200,40)
        geometry.addRoom("room:fixture-map:1","office",first*2,40,0,1)
        geometry.addRoom("room:fixture-map:2","library",first*2,40,0,1)
        geometry.addRoom("room:fixture-map:3","storage",22,40,1,1)
        geometry.endBuilding({"fixture"})
        local records={entity("item:summary:joined","Joined definition"),entity("item:summary:empty","Empty definition"),
            entity("item:summary:chain","Chain definition"),
            {id="distribution:summary",kind="distribution",name="Chain distribution",claims={}},
            {id="item:summary:direct",kind="item",name="Direct definition",claims={{id="direct:placement",evidence="placement",applicability="matched",point=summaryPoint(10.5,0)}}},
            {id="item:summary:multi",kind="item",name="Multiple direct points",claims={
                {id="multi:zero",evidence="placement",applicability="matched",point=summaryPoint(10.5,0)},
                {id="multi:one",evidence="placement",applicability="matched",point=summaryPoint(11,1)}}},
            {id="item:summary:unknown",kind="item",name="Unknown direct floor",properties={point={x=10.5,y=20,mapId="fixture-map",label="keep"}},claims={}},
            {id="item:summary:firstseen",kind="item",name="Same native coordinates",properties={point={x=10.5,y=20,z=0,mapId="fixture-map",label="keep"}},claims={}},
            {id="item:summary:mixed",kind="item",name="Unknown and native floors",properties={point={x=10.5,y=20,mapId="fixture-map",label="keep"}},claims={}}}
        local relations={
            {id="summary:join:a",from="item:summary:joined",to="room:fixture-map:1",kind="possible_source"},
            {id="summary:join:b",from="item:summary:joined",to="room:fixture-map:2",kind="possible_source"},
            {id="summary:join:d",from="item:summary:joined",to="room:fixture-map:3",kind="possible_source"},
            {id="summary:firstseen:a",from="item:summary:firstseen",to="room:fixture-map:1",kind="possible_source"},
            {id="summary:mixed:a",from="item:summary:mixed",to="room:fixture-map:1",kind="possible_source"},
            {id="summary:chain:class",from="item:summary:chain",to="distribution:summary",kind="possible_source"},
            {id="summary:chain:room",from="distribution:summary",to="room:fixture-map:1",kind="possible_source"}}
        local source=Catalog.recordSource(geometry.finish("summary-geometry-"..self.contentRevision))
        return Scheduler.job("local-catalog",5,"summary-native-"..self.contentRevision,function()
            return {sourceId="local_game",signature="summary-native-"..self.contentRevision,manifest={sourceClass="local",lineageId="summary-native"},
                recordSource=source,records=records,relations=relations,coverage={state="complete",definitions="complete",locations="complete"}}
        end)
    end
    local state=world({bridge=bridge})
    action(state.app,{type="query",text='kind = item'});settle(state.app)
    action(state.app,{type="selectAll"});settle(state.app)
    return state
end

local function summaryPrepare(state,ids,request)
    action(state.app,{type="prepareSelectionDetails",ids=ids,requestId=request});settle(state.app)
    local details=state.app:view().selection.details
    equal(details.status,"ready");equal(details.preparedCount,#ids)
    local rows={}
    for _,row in ipairs(details.rows) do rows[row.id]=row;equal(row.locations,nil,"published rows have no point array") end
    return rows,details
end

test("Location count summaries preserve direct points empty rows and scratch predicates through App",function()
    local state=summaryWorld()
    local basicCounts={["item:summary:direct"]=1,["item:summary:multi"]=0,["item:summary:empty"]=0,["item:summary:unknown"]=1,["item:summary:mixed"]=1,["item:summary:joined"]=0}
    for _,row in ipairs(state.app.results.rows) do
        if basicCounts[row.id]~=nil then equal(row.locationCount,basicCounts[row.id],row.id);equal(row.locations,nil) end
    end
    local rows=summaryPrepare(state,{"item:summary:direct","item:summary:multi","item:summary:empty","item:summary:unknown","item:summary:mixed","item:summary:firstseen"},"summary-shapes")
    local direct=rows["item:summary:direct"]
    equal(direct.locationCount,1);equal(direct.point.x,10.5);equal(direct.point.y,20);equal(direct.point.z,0)
    equal(direct.point,direct.entity.claims[1].point);equal(direct.requiresLocationChoice,false);equal(direct.locationsComplete,true)
    equal(direct.entity.point,nil,"preparation does not assign a point to the canonical entity")
    local selected=state.app:_selectedEntity(direct.id)
    equal(selected.locationCount,nil,"canonical selected entity has no prepared summary");equal(selected.point,nil);equal(selected.locations,nil)
    action(state.app,{type="createPlan",ids={direct.id}});settle(state.app)
    equal(state.app.plan.stops[1].target.x,10.5);equal(state.app.plan.stops[1].target.y,20)
    local multi=rows["item:summary:multi"]
    equal(multi.locationCount,2);equal(multi.point,nil);equal(Candidates.count(multi.locationCandidates),0)
    equal(multi.requiresLocationChoice,true);equal(multi.locationsComplete,true)
    rejected(state.app,{type="createPlan",ids={multi.id}})
    local empty=rows["item:summary:empty"]
    equal(empty.locationCount,0);equal(empty.point,nil);equal(empty.locationsComplete,true);equal(empty.requiresLocationChoice,false)
    equal(state.app:_selectedEntity(empty.id).locationCount,nil,"complete empty selection uses the canonical entity")
    local unknown=rows["item:summary:unknown"]
    equal(unknown.locationCount,1);equal(unknown.point.z,nil);equal(unknown.point.label,"keep")
    equal(unknown.point,unknown.entity.properties.point)
    local first=rows["item:summary:firstseen"]
    equal(first.locationCount,1);equal(first.point.label,"keep");equal(first.point,first.entity.properties.point)
    equal(first.requiresLocationChoice,true);equal(Candidates.at(first.locationCandidates,1).point.x,10.5)
    equal(Candidates.at(first.locationCandidates,1).point.z,0);equal(Candidates.at(first.locationCandidates,1).point.label,nil)
    local mixed=rows["item:summary:mixed"]
    equal(mixed.locationCount,2);equal(mixed.point,nil);equal(Candidates.count(mixed.locationCandidates),1)
    equal(Candidates.at(mixed.locationCandidates,1).point.z,0)
    for _,case in ipairs({
        {'id = "item:summary:unknown" AND floor = 0',0,1},
        {'id = "item:summary:unknown" AND floor IS UNKNOWN',1,0},
        {'id = "item:summary:multi" AND floor = 1',1,0},
        {'id = "item:summary:multi" AND x = 10.5',0,1},
        {'id = "item:summary:mixed" AND floor = 0',1,0}}) do
        action(state.app,{type="query",text=case[1]});settle(state.app)
        equal(state.app.results.total,case[2],case[1]);equal(state.app.results.unknown,case[3],case[1])
    end
    state.app:shutdown()
end)

test("Location count keeps colocated native choices pin arrays Show and route identities",function()
    local state=summaryWorld()
    local rows,details=summaryPrepare(state,{"item:summary:joined"},"summary-native-choices")
    local row=rows["item:summary:joined"]
    equal(row.locationCount,2);equal(row.point,nil);equal(row.locationsComplete,true);equal(row.requiresLocationChoice,true)
    equal(Candidates.count(row.locationCandidates),3);equal(row.entity.point,nil)
    for index,expected in ipairs({
        {"room:fixture-map:1",10.5,0,"summary:join:a"},
        {"room:fixture-map:2",10.5,0,"summary:join:b"},
        {"room:fixture-map:3",11,1,"summary:join:d"}}) do
        local candidate=Candidates.at(row.locationCandidates,index)
        equal(candidate.locationId,expected[1]);equal(candidate.point.x,expected[2]);equal(candidate.point.y,20)
        equal(candidate.point.z,expected[3]);equal(candidate.point.mapId,"fixture-map")
        equal(candidate.relationIds[1],expected[4]);equal(candidate.placementEvidence[1].id,"placement:"..expected[1])
        equal(candidate.placementEvidence[1].evidence,"placement");equal(candidate.approachRequired,true)
        equal(candidate.approachStatus,"requires_review")
    end
    action(state.app,{type="showSelection",ids={row.id},selectionContextToken=details.contextToken})
    equal(state.app.shownIds[1],row.id)
    action(state.app,{type="createPlan",targets={{id=row.id,locationId="room:fixture-map:1",target=summaryPoint(10.5,0)}}})
    settle(state.app)
    equal(state.app.plan.stops[1].targetId,row.id);equal(state.app.plan.stops[1].locationId,"room:fixture-map:1")
    equal(state.app.plan.stops[1].target.x,10.5);equal(state.app.plan.stops[1].target.y,20)
    equal(state.app.plan.stops[1].approachRequired,true)
    rows,details=summaryPrepare(state,{row.id},"summary-add-route-context")
    action(state.app,{type="addToPlan",targets={{id=row.id,locationId="room:fixture-map:2",target=summaryPoint(10.5,0)}}})
    settle(state.app)
    equal(state.app.plan.stops[2].locationId,"room:fixture-map:2");equal(state.app.plan.stops[2].target.x,10.5)
    rows,details=summaryPrepare(state,{row.id},"summary-pin-context")
    for _,id in ipairs({"room:fixture-map:1","room:fixture-map:2"}) do
        action(state.app,{type="pinSelection",ids={row.id},locations={{id=row.id,point=summaryPoint(10.5,0),locationId=id}},selectionContextToken=details.contextToken})
        equal(state.app.annotations[row.id].point.x,10.5);equal(state.app.annotations[row.id].point.y,20)
        equal(state.app.annotations[row.id].locationId,id)
    end
    rejected(state.app,{type="pinSelection",ids={row.id},locations={{id=row.id,point=summaryPoint(10.5,0),locationId="room:fixture-map:3"}},selectionContextToken=details.contextToken})
    rejected(state.app,{type="pinSelection",ids={row.id},locations={[2]={id=row.id,point=summaryPoint(10.5,0),locationId="room:fixture-map:1"}},selectionContextToken=details.contextToken})
    state.app:shutdown()
end)

test("Location count held native candidates keep their old source after replacement and Clear",function()
    local state=summaryWorld()
    local rows=summaryPrepare(state,{"item:summary:joined"},"summary-held-native")
    local held=rows["item:summary:joined"]
    state.bridge.contentRevision=2
    action(state.app,{type="rebuildLocal"});settle(state.app)
    equal(Candidates.at(held.locationCandidates,1).point.x,10.5)
    action(state.app,{type="clearSelection"})
    action(state.app,{type="query",text='id = "item:summary:joined"'});settle(state.app)
    action(state.app,{type="selectAll"});settle(state.app)
    local fresh=summaryPrepare(state,{"item:summary:joined"},"summary-new-native")["item:summary:joined"]
    equal(fresh.locationCount,2);equal(Candidates.at(fresh.locationCandidates,1).point.x,99)
    equal(Candidates.at(held.locationCandidates,1).point.x,10.5)
    action(state.app,{type="showSelection",ids={fresh.id}})
    action(state.app,{type="addWaypoint",name="Keep pin",point=summaryPoint(50,0)});settle(state.app)
    action(state.app,{type="inspect",id=fresh.id});settle(state.app)
    local query,inspector,shown,waypoint=state.app.results,state.app.inspector,state.app.shownIds,state.app.waypoints[1]
    action(state.app,{type="clearSelection"})
    equal(#state.app._preparedOrder,0);equal(Tables.any(state.app._preparedRows),false);equal(Tables.any(state.app.selectedRows),false)
    equal(state.app.results,query);equal(state.app.inspector,inspector);equal(state.app.shownIds,shown);equal(state.app.waypoints[1],waypoint)
    equal(Candidates.at(held.locationCandidates,1).point.x,10.5)
    state.app:shutdown()
end)

test("Location count incomplete empty preparation is uncached and cancellation cannot republish",function()
    local state=summaryWorld()
    local context=state.app:_selectedContext("item:summary:chain")
    context.options.maxLocationVisits=1
    action(state.app,{type="prepareSelectionDetails",ids={"item:summary:chain"},requestId="summary-incomplete-empty"});settle(state.app)
    equal(state.app:view().selection.details.status,"error")
    equal(state.app._preparedRows["item:summary:chain"],nil)
    context.options.maxLocationVisits=nil
    action(state.app,{type="prepareSelectionDetails",ids={"item:summary:joined"},requestId="summary-cancelled"})
    equal(state.app:view().selection.details.status,"pending")
    action(state.app,{type="clearSelection"});settle(state.app)
    equal(state.app:view().selection.details.status,"error");equal(state.app:view().selection.details.requestId,"summary-cancelled")
    equal(#state.app:view().selection.details.rows,0);equal(#state.app._preparedOrder,0);equal(state.app._preparedRows["item:summary:joined"],nil)
    equal(state.app:view().selection.count,0)
    state.app:shutdown()
end)

print("App workflows: " .. passed .. " passed, " .. failed .. " failed")
assert(failed==0, tostring(failed) .. " public App workflow checks failed")
return "PASS public App workflows"
