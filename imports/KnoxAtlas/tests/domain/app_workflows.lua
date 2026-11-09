local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end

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
    function bridge:visibleInventorySample() return nil end
    function bridge:rules() return {} end
    function bridge:isExplored() return true end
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
    equal(assert(Json.encode(view.inspector.evidence)),assert(Json.encode(row.evidence)))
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
    action(state.app,{type="loadPlan",planId=plan.id,discardDraft=true})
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
    local view=restored.app:view()
    assert(view.execution.id~=executionId); equal(view.execution.skipped[plan.stops[1].id],nil); equal(view.execution.objectives[plan.stops[1].id],nil)
    equal(findPlan(view,plan.id).stops[1].targetId,"place:depot"); equal(#view.plan.stops,2)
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
                action(state.app,{type="loadPlan",planId=state.app.library[1].id,settings="saved"})
                action(state.app,{type="applyPreview",previewId=state.app.preview.id})
            else
                action(state.app,{type="export",kind="plan",target="draft"})
                action(state.app,{type="import",kind="plan",text=state.app:view().exportText})
                action(state.app,{type="import",kind="plan",apply=true})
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
    action(state.app,{type="loadPlan",planId=state.app.library[1].id,settings="saved"})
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
    local row=state.app:view().results.rows[1]
    equal(row.name,"Native hand hammer"); equal(#row.locationCandidates,1)
    local candidate=row.locationCandidates[1]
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
    equal(#state.app:view().results.rows[1].locationCandidates,0,"Global distribution classes cannot invent mapped rooms")
    action(state.app,{type="setSource",sourceId="pz_base_42_21",domains={"distributions"}}); settle(state.app)
    action(state.app,{type="query",text='id = "item:Base.Hammer"'}); settle(state.app)
    equal(#state.app:view().results.rows[1].locationCandidates,0)
    action(state.app,{type="setSource",sourceId="pz_base_42_21",allDomains=true}); settle(state.app)
    equal(#state.app:view().results.rows[1].locationCandidates,1)
    action(state.app,{type="setSource",sourceId="pz_base_42_21",enabled=false}); settle(state.app)
    equal(#state.app:view().results.rows[1].locationCandidates,0)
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
    equal(queued(view,"catalog-private"),true,"The private catalog update must still be pending")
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
    equal(state.app.results.rows[1].locationCandidates[1].locationId,"room:old")
    bridge.records[2].id="room:new"; bridge.records[2].claims[1].id="new-room"
    action(state.app,{type="rebuildLocal"}); settle(state.app)
    action(state.app,{type="query",text='id = "item:Base.Hammer"'}); settle(state.app)
    equal(state.app.results.rows[1].locationCandidates[1].locationId,"room:new")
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
    untilView(state.app,function() return state.app.catalog.entitiesById["item:Tool.Tool"]~=nil end,"early public definitions")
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
    untilView(state.app,function() return state.app.catalog.entitiesById[id]==nil end,"private delete publication")
    action(state.app,{type="query",text="Renamed camp"})
    untilView(state.app,function(value) return not state.app.searchPending and value.results.total==0 end,"deleted waypoint search")
    assert(state.app.nativePending and queued(state.app:view(),"local-catalog"))
    equal(state.app.scheduler.failed,0)
end)

test("Continuous observations finish coalesced private catalogs without manufacturing manual versions",function()
    local state=unfinishedNative()
    untilView(state.app,function() return state.app.catalog.entitiesById["item:Tool.Tool"]~=nil end,"early native definitions")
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
    equal(view.results.total,0); equal(state.app.catalog.entitiesById[records[1].id],nil)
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
    assert(state.app.catalog.entitiesById["provider:secret"])
    local read=state.bridge.readModFile
    state.bridge.readModFile=function() JobBoundary.fail("temporary fixture discovery failure") end
    action(state.app,{type="setSource",sourceId="fixture_pack",enabled=false}); settle(state.app)
    action(state.app,{type="addWaypoint",name="Safe private camp",point=point(35)}); settle(state.app)
    action(state.app,{type="query",text="Provider private-policy secret"}); settle(state.app)
    equal(state.app:view().results.total,0)
    equal(state.app.catalog.entitiesById["provider:secret"],nil)
    assert(state.app.catalogLanes.publicBlocked,"a failed refresh cannot authorize the retained old source partitions")
    state.bridge.readModFile=read
    action(state.app,{type="refreshSources"}); settle(state.app)
    equal(state.app.catalog.entitiesById["provider:secret"],nil)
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
    equal(#seed.ids,2452); assert(seed.coverage.partial and seed.coverage.unresolvedRelations>0)
    equal(seed.entitiesById["item:Tool.Tool"],nil)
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
    untilView(state.app,function() return public.ready~=seed and public.ready.entitiesById["item:Tool.Tool"]~=nil end,"complete current multi-source catalog")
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
    assert(native.entitiesById["item:Tool.Tool"] and #native.ids>2452)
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
    assert(result.entitiesById["provider:first"])
    action(state.app,{type="purgePublic",sourceId="first_pack"})
    equal(state.app.catalog.entitiesById["provider:first"],nil)
    assert(state.app.catalog.entitiesById[privateId],"Private catalog remains available immediately")
    complete(result,nil)
    local ready=state.app.catalogLanes.public.ready
    assert(not ready or not ready.entitiesById["provider:first"],"An older build cannot restore purged public data")
    local view=settle(state.app)
    equal(state.app.catalog.entitiesById["provider:first"],nil)
    assert(state.app.catalog.entitiesById["provider:second"] and state.app.catalog.entitiesById[privateId])
    action(state.app,{type="refreshSources",sourceId="first_pack"}); settle(state.app)
    assert(state.app.catalog.entitiesById["provider:first"],"A later explicit refresh may load the installed source again")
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

print("App workflows: " .. passed .. " passed, " .. failed .. " failed")
assert(failed==0, tostring(failed) .. " public App workflow checks failed")
return "PASS public App workflows"
