local root=(arg and arg[0] or ""):match("^(.*)/tests/domain/ui_dataflow.lua$") or "."
if not package then
    package={path="",preload={}}
    local nativeRequire=require
    require=function(name)
        if package.preload[name] then return package.preload[name]() end
        return nativeRequire(name)
    end
end
package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path

local classes={}
ISPanelJoypad={derive=function(self,name) local class=setmetatable({},{__index=self}); classes[name]=class; return class end}
for _,name in ipairs({"ISPanelJoypad","ISButton","ISTextEntryBox","ISComboBox","ISLabel","ISContextMenu","Maps/ISWorldMap","Maps/ISMiniMap"}) do package.preload["ISUI/"..name]=function() return true end end
getTextOrNull=function() return nil end
Keyboard={KEY_TAB=1,KEY_RETURN=2,KEY_UP=3,KEY_DOWN=4}
isShiftKeyDown=function() return false end
local now=0
getTimestampMs=function() return now end
UIFont={Small=1,Medium=2,Large=3}
getTextManager=function() return {MeasureStringX=function(_,_,text) return #text*7 end,getFontHeight=function() return 16 end} end

local fixtureScreenWidth,fixtureScreenHeight=1280,720
getCore=function() return {isDoingTextEntry=function() return false end,getScreenWidth=function() return fixtureScreenWidth end,getScreenHeight=function() return fixtureScreenHeight end} end
getText=function(key) assert(key=="IGUI_GamePaused"); return "- Game Paused -" end
local UI=require "KnoxAtlas/UI"
local Overlay=require "KnoxAtlas/MapOverlay"
local Routing=require "KnoxAtlas/Routing"
local Settings=require "KnoxAtlas/Settings"
local Fixture=dofile(root.."/tests/support/learning_fixture.lua")
local Workspace=classes.KnoxAtlasWorkspace
local passed=0
local function test(name,run) run(); passed=passed+1; print("PASS "..name) end
local function finish(job)
    for _=1,10000 do
        local state=job.step(100)
        if state.done then assert(not state.error,state.error); return state.result end
    end
    error("fixture job exceeded its bound")
end
local function workspace(view)
    view.settings=view.settings or {values=Settings.defaults()}
    local selectedIds=view.selection and view.selection.entityIds or {}
    if view.selection then
        view.selection.count=view.selection.count or #selectedIds
        view.selection.token=view.selection.token or "fixture-selection"
        view.selection.entityIds={}
        for index=1,math.min(100,#selectedIds) do view.selection.entityIds[index]=selectedIds[index] end
        view.selection.entityIdsComplete=view.selection.count<=#view.selection.entityIds
    end
    local app={playerNum=0,view=function() return view end,dispatch=function(self,action) self.action=action; return true end}
    function app:selectionContains(id)
        for _,selected in ipairs(selectedIds) do if selected==id then return true end end
        return false
    end
    function app:selectionIds(offset,limit,token)
        local selection=view.selection or {}
        if token and token~=selection.token then return nil,"The selection or source policy changed. Read the selection again." end
        assert(limit<=100)
        local ids={};for index=offset+1,math.min(offset+limit,#selectedIds) do ids[#ids+1]=selectedIds[index] end
        return {ids=ids,offset=offset,limit=limit,count=selection.count or 0,token=selection.token,complete=offset+#ids>=(selection.count or 0)}
    end
    local work=setmetatable({app=app,x=0,y=0},{__index=Workspace})
    work.form=function(self,title,fields,actions,description)
        local sheet={controls={}}
        for _,field in ipairs(fields) do sheet.controls[field.key]={field=field,control={options={}}} end
        self.dialog={title=title,fields=fields,actions=actions,description=description,sheet=sheet}
        return sheet
    end
    return work,app
end
local function field(work,key)
    for _,value in ipairs(work.dialog.fields) do if value.key==key then return value end end
end
local function activate(work,title,changes)
    local values={}
    for _,value in ipairs(work.dialog.fields) do values[value.key]=value.value end
    for key,value in pairs(changes or {}) do values[key]=value end
    for _,action in ipairs(work.dialog.actions) do if action.label==title then return action.run(values) end end
    error("dialog action unavailable "..title)
end

test("a name-only inspector edit preserves the authored hidden waypoint",function()
    local authored={id="waypoint:camp",kind="waypoint",name="Night camp",note="Native GUI creation before native extraction finishes",
        point={x=10614.5,y=9813.25,z=2},tags={"fuel","overnight"},collection="Supply runs",visible=false,
        properties={note="Older indexed note",tags={"older"}}}
    local view={waypoints={{id="waypoint:other",name="Other",note="Other note"},authored},map={position={x=1,y=2,z=0}},
        inspector={kind="entity",entity={id="waypoint:camp",kind="waypoint",name="Older indexed name",point={x=10,y=20,z=0},
            properties={note="Older indexed note",tags={"older"}}}}}
    local work,app=workspace(view)
    work.browser=function(self,title,rows,action) self.pick=action end
    work:inspectorActions(); work.pick({id="editWaypoint"})
    assert(work.dialog.title=="Edit waypoint" and field(work,"name").value=="Night camp")
    assert(field(work,"note").value=="Native GUI creation before native extraction finishes" and field(work,"tags").value=="fuel,overnight")
    assert(field(work,"collection").value=="Supply runs" and field(work,"visible").value==false)
    assert(field(work,"x").value==10614.5 and field(work,"y").value==9813.25 and field(work,"z").value==2)
    activate(work,"Save waypoint",{name="Renamed night camp"})
    local saved=app.action
    assert(saved.type=="editWaypoint" and saved.id=="waypoint:camp" and saved.name=="Renamed night camp")
    assert(saved.note=="Native GUI creation before native extraction finishes" and #saved.tags==2 and saved.tags[1]=="fuel" and saved.tags[2]=="overnight")
    assert(saved.collection=="Supply runs" and saved.visible==false)
    assert(saved.point.x==10614.5 and saved.point.y==9813.25 and saved.point.z==2,"a name-only edit must retain the authored coordinates")
    assert(authored.name=="Night camp" and authored.note=="Native GUI creation before native extraction finishes" and authored.visible==false,"opening and submitting the form must not mutate the view record")
    app.action=nil
    work:inspectorActions(); work.pick({id="editWaypoint"}); activate(work,"Cancel",{name="Discarded name",note="Discarded note",visible=true})
    assert(app.action==nil and authored.name=="Night camp" and authored.visible==false,"cancelling an edit must dispatch nothing and retain the authored record")
end)

test("normalized-only waypoint callers retain indexed notes and tags without inventing a folder",function()
    local work,app=workspace({waypoints={{id="waypoint:other",note="Unrelated"}}})
    work:waypoint({id="waypoint:indexed",kind="waypoint",name="Indexed camp",point={x=50,y=60,z=1},
        properties={note="Read from the catalog",tags={"medical","quiet"},collection="Not an authored folder"}})
    assert(field(work,"note").value=="Read from the catalog" and field(work,"tags").value=="medical,quiet")
    assert(field(work,"collection").value=="","a catalog property is not an authored folder")
    activate(work,"Save waypoint",{name="Renamed indexed camp"})
    assert(app.action.type=="editWaypoint" and app.action.id=="waypoint:indexed" and app.action.note=="Read from the catalog")
    assert(#app.action.tags==2 and app.action.tags[1]=="medical" and app.action.tags[2]=="quiet" and app.action.collection=="")
end)

test("new waypoints keep private creation defaults and cancellation dispatches nothing",function()
    local work,app=workspace({map={position={x=100.5,y=200.25,z=3}},waypoints={{id="waypoint:existing",name="Existing",note="Private",tags={"old"},collection="Old folder",visible=false}}})
    work:waypoint()
    assert(work.dialog.title=="Add waypoint" and field(work,"name").value=="" and field(work,"note").value=="")
    assert(field(work,"tags").value=="" and field(work,"collection").value=="" and field(work,"visible").value==true)
    assert(field(work,"x").value==100.5 and field(work,"y").value==200.25 and field(work,"z").value==3)
    activate(work,"Cancel",{name="Discarded waypoint"})
    assert(app.action==nil,"cancelling creation must not add a waypoint")
    work:waypoint(nil,{x=300.5,y=400.25})
    assert(field(work,"x").value==300.5 and field(work,"y").value==400.25 and field(work,"z").value==0)
    activate(work,"Save waypoint",{name="New supply stop"})
    assert(app.action.type=="addWaypoint" and app.action.id==nil and app.action.name=="New supply stop")
    assert(app.action.note=="" and #app.action.tags==0 and app.action.collection=="" and app.action.visible==true)
    assert(app.action.point.x==300.5 and app.action.point.y==400.25 and app.action.point.z==0)
end)

test("unknown-level streets retain review while verified intervals remain bindable",function()
    local points={{x=0,y=0},{x=100,y=0}}
    local graph=finish(Routing.graphJob({{id="road",sourceId="native",mapSignature="map",points=points}}))
    local section=Overlay.section({id="road",geometry=points,anchor={sourceId="native",mapSignature="map"}},1,0.5,80)
    assert(section.geometry[1].z==nil and section.geometry[2].z==nil and section.anchor.z==nil,"a selected street cannot invent ground-level evidence")
    local bound,warnings=Routing.bindChoices(graph,{{id="chosen",mode="must",direction="either",anchor=section.anchor}})
    assert(bound[1].binding=="needs_review" and #warnings==1 and bound[1].anchor.z==nil,"an unknown floor cannot become a verified traversal merely because the source geometry matches")
    local knownPoints={{x=0,y=0,z=0},{x=100,y=0,z=0}}
    local knownGraph=finish(Routing.graphJob({{id="road",sourceId="native",mapSignature="map",points=knownPoints}}))
    local unresolved=Routing.bindChoices(knownGraph,{{id="unknown",mode="must",direction="either",anchor=section.anchor}})
    assert(unresolved[1].binding=="needs_review" and unresolved[1].anchor.z==nil,"unknown anchors cannot auto-bind to a nearby ground road")
    local knownSection=Overlay.section({id="road",geometry=knownPoints,anchor={sourceId="native",mapSignature="map"}},1,0.5,80)
    local verified,issues=Routing.bindChoices(knownGraph,{{id="verified",mode="must",direction="either",anchor=knownSection.anchor}})
    assert(verified[1].binding=="matched" and #issues==0,"a uniquely matching verified native floor remains usable")
end)

test("legacy objective values reopen without changing the player's objective",function()
    for stored,expected in pairs({distance="shortest",time="fastest",risk="exposure"}) do
        local work,app=workspace({plan={settings={objective=stored}}})
        work:routePreferences()
        assert(field(work,"objective").value==expected)
        activate(work,"Preview preferences")
        assert(app.action.edit.settings.objective==expected)
    end
end)

test("filter defaults retain typed composition and hide disabled expression creation",function()
    local view={settings={values=Settings.defaults()}}
    local work,app=workspace(view)
    work.search={getText=function() return 'name IN ("Nails")' end,setText=function(self,text) self.text=text end}
    work.closeSheet=function() end
    view.settings.values["search.combine"]="any"
    view.settings.values["search.regex"]=false
    work:showFilters()
    assert(field(work,"join").value=="OR")
    for _,option in ipairs(field(work,"operator").options) do assert(option~="MATCHES","disabled regex cannot be offered by the filter editor") end
    work.browser=function(self,title,rows,action) self.pick=action; self.browserRows=rows end
    work:showFacets({kind={values={item=4}}})
    for _,row in ipairs(work.browserRows) do if row.field=="kind" then work.pick(row) end end
    assert(app.action.type=="setQueryAst" and app.action.ast.type=="or" and app.action.ast.children[2].values[1].value=="item")
    view.settings.values["search.combine"]="not"
    work:showFacets({kind={values={vehicle=2}}})
    for _,row in ipairs(work.browserRows) do if row.field=="kind" then work.pick(row) end end
    assert(app.action.ast.type=="and" and app.action.ast.children[2].type=="not" and app.action.ast.children[2].child.values[1].value=="vehicle")
end)

test("new road edits honor defaults while existing choices retain saved intent",function()
    local view={plan={settings={},roads={}},settings={values=Settings.defaults()}}
    view.settings.values["route.roadMode"]="avoid"; view.settings.values["route.roadDirection"]="reverse"; view.settings.values["route.recalculationScope"]="remaining"
    local work=workspace(view)
    local leg={id="leg-a>b",fromStopId="a",toStopId="b",edges={}}
    work:editLeg({leg=leg}); assert(field(work,"scope").value=="remaining")
    local road={id="road",geometry={{x=0,y=0},{x=100,y=0}}}
    work:editRoad(road,leg)
    assert(field(work,"mode").value=="avoid" and field(work,"direction").value=="reverse" and field(work,"scope").value=="remaining")
    road.mode="must"; road.direction="forward"
    work:editRoad(road,leg)
    assert(field(work,"mode").value=="must" and field(work,"direction").value=="forward","editing an existing choice cannot replace the player's saved direction or rule")
end)

test("memory annotations expose own storage and explicitly clear an empty reminder",function()
    local view={inspector={id="memory",properties={memoryId="crate",ownStorage=true,note="Tools",reminderGameHours=90}}}
    local work,app=workspace(view)
    work.browser=function(self,title,rows,action) self.pick=action end
    work:inspectorActions(); work.pick({id="memoryNote"})
    assert(field(work,"ownStorage").value==true)
    activate(work,"Save",{ownStorage=false,reminder=false})
    assert(app.action.type=="annotateMemory" and app.action.memoryId=="crate" and app.action.ownStorage==false and app.action.reminderGameHours==false)
    work:inspectorActions(); work.pick({id="memoryNote"}); activate(work,"Save",{ownStorage=true,reminder=120})
    assert(app.action.ownStorage==true and app.action.reminderGameHours==120)
    view.inspector.properties.remindersEnabled=false
    work:inspectorActions(); work.pick({id="memoryNote"}); activate(work,"Save",{note="Updated note",reminder=false})
    assert(field(work,"reminder").readOnly and app.action.reminderGameHours==nil,"editing a note cannot erase a retained reminder hidden by its display preference")
    assert(Settings.byKey["storage.retentionDays"].units=="game days" and Settings.byKey["storage.aggregateDays"].units=="game days")
end)

test("unverified physical distance controls explain why guidance remains in tiles",function()
    local work,app=workspace({capabilities={}})
    local form=work.form
    work.form=function(self,...)
        local sheet=form(self,...)
        sheet.actionButtons={{setEnable=function(self,enabled) self.enabled=enabled end}}
        return sheet
    end
    work:editSetting(Settings.byKey["navigation.units"])
    assert(field(work,"value").readOnly and work.dialog.sheet.actionButtons[1].enabled==false)
    assert(work.dialog.description:find("Guidance uses native tiles.",1,true))
    assert(activate(work,"Apply",{value="metric",scope="session"})==false and app.action==nil)
end)

test("memory label visibility does not hide other markers or their geometry",function()
    local view={settings={values=Settings.defaults()},map={markers={{id="memory",point={x=10,y=10},evidence="observation",memory=true,label="Tool crate"},{id="waypoint",point={x=80,y=10},evidence="annotation",label="Home"}}}}
    local labels,geometry={},0
    local map={width=200,height=100,mapAPI={worldToUIX=function(_,x) return x end,worldToUIY=function(_,_,y) return y end},drawRect=function() geometry=geometry+1 end,drawRectBorder=function() geometry=geometry+1 end,drawText=function(_,text) labels[#labels+1]=text end}
    view.settings.values["memory.labels"]=false
    Overlay.draw(map,view)
    assert(#labels==1 and labels[1]=="Home" and geometry>0)
    labels={}; view.settings.values["memory.labels"]=true; Overlay.draw(map,view)
    assert(#labels==2)
end)

test("paved-only selected in the dialog rejects a dirt-only route",function()
    local graph=finish(Routing.graphJob({{id="dirt",points={{x=0,y=0,z=0},{x=100,y=0,z=0}},properties={surface="dirt",paved=false,highway=false}}}))
    local plan=assert(Routing.newPlan({{id="depot",point={x=100,y=0,z=0}}},{mode="fixed",point={x=0,y=0,z=0}},{objective="shortest"},{id="fixture"}))
    local before=finish(Routing.calculateJob(graph,plan,{suppressAlternatives=true}))
    assert(before.feasible and before.distanceTiles==100,"the unconstrained dirt road is exactly 100 tiles")
    local work,app=workspace({plan=plan})
    work:routePreferences(); activate(work,"Preview preferences",{surfaceRule="paved_only"})
    local changed=assert(Routing.edit(plan,app.action.edit))
    local after=finish(Routing.calculateJob(graph,changed,{suppressAlternatives=true}))
    assert(not after.feasible,"paved-only cannot route across the only dirt road")
end)

test("from-row recalculation starts at the selected leg's origin boundary",function()
    local work,app=workspace({plan={settings={},roads={}}})
    local leg={id="leg-a>b",fromStopId="a",toStopId="b",edges={}}
    work:editLeg({leg=leg}); activate(work,"Preview route",{scope="fromStop"})
    assert(app.action.scope.kind=="fromStop" and app.action.scope.stopId=="a" and app.action.scope.legId==nil)
    work:editRoad({id="road",geometry={{x=0,y=0},{x=100,y=0}}},leg)
    activate(work,"Preview choice",{scope="fromStop",leg=leg.id})
    assert(app.action.scope.stopId=="a" and app.action.scope.legId==nil)
end)

test("library settings control replacement and require a choice when configured to ask",function()
    local view={plan={dirty=true},settings={values=Settings.defaults()}}
    view.settings.values["library.confirmReplace"]=false
    local work,app=workspace(view)
    local continued=false
    work:replaceDraft(function() continued=true end)
    assert(continued,"disabled replacement confirmation must not open a confirmation dialog")
    view.settings.values["library.loadSettings"]="current"
    work:libraryActions({id="saved",name="Morning trip"}); activate(work,"Load preview")
    assert(app.action.settings=="current" and app.action.discardDraft==true)
    view.settings.values["library.loadSettings"]="ask"
    work:libraryActions({id="saved",name="Morning trip"})
    app.action=nil; assert(activate(work,"Load preview")==false and app.action==nil,"ask cannot silently use the first preference option")
    activate(work,"Load preview",{settings="saved"}); assert(app.action.settings=="saved")
    view.settings.values["library.confirmDelete"]=false
    work:libraryActions({id="saved",name="Morning trip"}); activate(work,"More"); activate(work,"Delete")
    assert(app.action.type=="deletePlan" and app.action.planId=="saved")
    view.settings.values["library.confirmDelete"]=true
    work:libraryActions({id="saved",name="Morning trip"}); activate(work,"More"); app.action=nil; activate(work,"Delete")
    assert(work.dialog.title=="Delete saved route" and app.action==nil,"enabled deletion confirmation must wait for an explicit confirmation")
end)

test("trip defaults preserve separate new, resume, and selected-stop actions",function()
    local view={plan={stops={{id="a",label="Depot"}}},settings={values=Settings.defaults()}}
    view.settings.values["library.startMode"]="resume"
    local work,app=workspace(view)
    work:startTrip()
    assert(work.dialog.actions[1].label=="Resume this trip")
    activate(work,"Resume this trip"); assert(app.action.mode=="resume")
    app.action=nil; assert(activate(work,"From selected stop")==false and app.action==nil)
    activate(work,"From selected stop",{stopId="a"}); assert(app.action.mode=="selected" and app.action.stopId=="a")
end)

test("route exports distinguish the working draft and saved template and honor progress preference",function()
    local view={settings={values=Settings.defaults()}}
    view.settings.values["library.exportProgress"]=true
    local work,app=workspace(view)
    work:exportData("plan","same-id","draft"); activate(work,"Export")
    assert(app.action.target=="draft" and app.action.includeExecution==true)
    work:exportData("plan","same-id","saved"); activate(work,"Export",{includeExecution=false})
    assert(app.action.target=="saved" and app.action.includeExecution==false)
end)

test("load previews show intent and compatibility without starting guidance",function()
    local work=workspace({preview={id="load",kind="load",status="ready",summary="Review the saved route",warnings={"Map changed"},plan={name="Morning trip",origin={mode="current"},settings={objective="fastest"},stops={{id="depot",label="Depot",target={x=100,y=20,z=1}}},roads={{id="chosen",mode="must",direction="forward",fromStopId="origin",toStopId="depot",anchor={sourceId="native"}}}}}})
    work:previewActions()
    for _,text in ipairs({"Morning trip","Depot","100","20","fastest","must","forward","Map changed","Review the saved route"}) do assert(work.dialog.description:find(text,1,true),"preview omits "..text) end
    assert(activate(work,"Show on map")==nil,"showing the preview must not dispatch a trip start")
end)

test("Tab skips hidden controls and scrolls the focused form field into view",function()
    local work=workspace({})
    local body={height=100,scroll=0,getAbsoluteY=function() return 0 end,getYScroll=function(self) return self.scroll end,getScrollHeight=function() return 300 end,setYScroll=function(self,value) self.scroll=value end}
    local hidden={isReallyVisible=function() return false end,focus=function() error("hidden control received focus") end}
    local shown={parent=body,height=28,isReallyVisible=function() return true end,getAbsoluteY=function() return 220+body.scroll end,focus=function(self) self.focused=true end}
    work.sheet={body=body,allJoypadButtons={hidden,shown}}
    assert(work:keyboard(Keyboard.KEY_TAB) and shown.focused)
    assert(body.scroll<=-154,"the focused field must fit inside the form's visible scroll region")
end)

test("combo arrows wrap selections and preserve callback arguments",function()
    local work=workspace({})
    assert(work:keyboard(Keyboard.KEY_UP)==false and work:keyboard(Keyboard.KEY_DOWN)==false,"arrows without an owned control stay unhandled")
    local target,firstArg={},{}
    local callbacks=0
    local combo={options={"one","two","three"},selected=1,target=target,onChangeArgs={firstArg,false},isReallyVisible=function() return true end}
    local callbackIndex
    combo.onChange=function(gotTarget,control,first,second)
        assert(gotTarget==target and control==combo and first==firstArg and second==false,"selection changes retain the callback target, control, and arguments")
        callbacks=callbacks+1; callbackIndex=control.selected
    end
    work.keyboardControl=combo
    local function press(key,expected)
        local before=callbacks
        assert(work:keyboard(key)==true and combo.selected==expected,"the owned combo must select the expected option")
        assert(callbacks==before+1 and callbackIndex==expected,"the callback observes the selected option exactly once")
        assert(work.keyboardControl==combo,"selection changes retain keyboard ownership")
    end
    press(Keyboard.KEY_UP,3)
    press(Keyboard.KEY_DOWN,1)
    press(Keyboard.KEY_DOWN,2)
    press(Keyboard.KEY_UP,1)
    for _,options in ipairs({{"only"},{}}) do
        combo.options=options; combo.selected=1
        press(Keyboard.KEY_UP,1)
        press(Keyboard.KEY_DOWN,1)
    end
    combo.options={"one","two","three"}; combo.selected=1; combo.onChange=nil
    local before=callbacks
    assert(work:keyboard(Keyboard.KEY_DOWN)==true and combo.selected==2 and callbacks==before,"a combo without a callback still changes its selection")
end)

local Element={}
function Element:setX(value) self.x=value end
function Element:setY(value) self.y=value end
function Element:setWidth(value) self.width=value end
function Element:setHeight(value) self.height=value end
function Element:setTitle(value) self.title=value end
function Element:setName(value) self.name=value end
function Element:setEnable(value) self.enable=value end
function Element:setRows(value) self.rows=value end
function Element:isFocused() return false end
function Element:getText() return "" end
function Element:getInternalText() return self.internalText or self.text or "" end
function Element:getChildren() return self.children end
function Element:setVisible(value) self.visible=value end
function Element:isReallyVisible() return self.visible~=false end
function Element:initialise() end
function Element:render() end
function Element:unfocus() self.focused=false end
function Element:focus() self.focused=true end
function Element:setClearButton() end
function Element:setPlaceholderText(value) self.placeholder=value end
function Element:addScrollBars() end
function Element:setScrollChildren() end
function Element:setScrollHeight(value) self.scrollHeight=value end
function Element:getScrollHeight() return self.scrollHeight or self.height end
function Element:getYScroll() return self.scroll or 0 end
function Element:setYScroll(value) self.scroll=value end
function Element:setWantKeyEvents(value) self.wantKeyEvents=value end
function Element:setWantMouseEvents(value) self.wantMouseEvents=value end
function Element:autoGenerateJoypadButtonsLists() end
function Element:addChild(child) self.children[#self.children+1]=child; child.parent=self end
function Element:removeChild(child) for i=#self.children,1,-1 do if self.children[i]==child then table.remove(self.children,i) end end end
function Element:insertNewLineOfButtons(control) self.joypadButtonsY[#self.joypadButtonsY+1]={control}; self.allJoypadButtons[#self.allJoypadButtons+1]=control end
function Element:removeListOfButtons(row) for i,value in ipairs(self.joypadButtonsY) do if value==row then table.remove(self.joypadButtonsY,i); break end end end
function Element:getAbsoluteX() return self.x+(self.parent and self.parent:getAbsoluteX() or 0) end
function Element:getAbsoluteY() return self.y+(self.parent and self.parent:getAbsoluteY() or 0) end
local function element(x,y,w,h)
    return setmetatable({x=x or 0,y=y or 0,width=w or 100,height=h or 28,children={},joypadButtonsY={},allJoypadButtons={},joypadIndex=1},{__index=Element})
end
for key,value in pairs(Element) do ISPanelJoypad[key]=value end
function ISPanelJoypad:new(x,y,w,h)
    local value=element(x,y,w,h)
    return setmetatable(value,{__index=function(_,key) return self[key] or Element[key] end})
end
ISButton={new=function(_,x,y,w,h,title,target,callback)
    local control=element(x,y,w,h); control.title=title; control.target=target; control.onclick=callback
    control.forceClick=function(self) return self.onclick(self.target,self) end
    return control
end}
ISLabel={new=function(_,x,y,h,text)
    local control=element(x,y,100,h); control.name=text; return control
end}
ISTextEntryBox={new=function(_,text,x,y,w,h)
    local control=element(x,y,w,h); control.text=text; control.internalText=text
    control.getText=function(self) return self.text end
    control.setText=function(self,value) self.text=value; self.internalText=value end
    return control
end}
ISComboBox={new=function(_,x,y,w,h)
    local control=element(x,y,w,h); control.options={}; control.selected=1
    control.addOption=function(self,value) self.options[#self.options+1]=value end
    return control
end}
Joypad={BButton=1,YButton=2}
JoypadState={players={{player=0,focus={}}}}
getJoypadFocus=function(player) return JoypadState.players[player+1].focus end
setJoypadFocus=function(player,control)
    local data=JoypadState.players[player+1]
    if data.focus then data.focus.joyfocus=nil end
    data.focus=control; if control then control.joyfocus=data end
end
isJoypadLTPressed=function() return false end
isJoypadRTPressed=function() return false end
getSpecificPlayer=function() return {} end
getPlayerMiniMap=function() return nil end

local function exportWorkspace(view)
    local fixture,app=workspace(view)
    local originalLayout=Workspace.layout
    Workspace.layout=function() end
    local map=element(0,0,1280,720)
    local detach=UI.attach(map,app)
    Workspace.layout=originalLayout
    local work=map.children[1]
    work.form=fixture.form
    work.releaseFocus=function() end
    return work,app,detach
end

test("map overlays and interval previews remain below child sheets and detach restores native callbacks",function()
    local originalLayout=Workspace.layout; Workspace.layout=function() end
    local _,app=workspace({settings={values=Settings.defaults()}})
    local map=element(0,0,1280,720); local drawn={}
    local nativePre=function() drawn[#drawn+1]="native prerender" end
    local nativeRender=function() drawn[#drawn+1]="native render" end
    map.prerender=nativePre; map.render=nativeRender
    local originalDraw,originalEdit=Overlay.draw,Overlay.drawEdit
    Overlay.draw=function(target) assert(target==map); drawn[#drawn+1]="map overlay" end
    Overlay.drawEdit=function(target,edit)
        assert(target==map and edit.road.id=="preview")
        drawn[#drawn+1]="interval preview"
    end
    local detach=UI.attach(map,app); local work=map.children[1]
    work.releaseFocus=function() end; work.sheet={}; work.roadEdit={road={id="preview"}}
    map:prerender(); drawn[#drawn+1]="child sheet"; map:render()
    assert(table.concat(drawn,",")=="native prerender,map overlay,interval preview,child sheet,native render","native child sheets must cover map overlays without suppressing interval previews")
    detach(); detach()
    assert(map.prerender==nativePre and map.render==nativeRender and #map.children==0,"detaching twice must restore both native callbacks and remove Atlas controls")
    drawn={}; map:prerender(); map:render()
    assert(table.concat(drawn,",")=="native prerender,native render","detached maps must not draw Atlas overlays")
    Overlay.draw,Overlay.drawEdit=originalDraw,originalEdit; Workspace.layout=originalLayout
end)

test("Full Atlas presentation precedes native draw queues and survives ordinary close and save",function()
    local originalLayout=Workspace.layout; Workspace.layout=function() end
    local prefs=Settings.defaults(); prefs["map.reveal"]="full"; prefs["map.orientation"]="north"
    local view={settings={values=prefs},capabilities={fullAtlas=true},map={position={x=150,y=250}},
        execution={status="active"},guidance={maneuver={kind="left",distanceTiles=60}}}
    local _,app=workspace(view)
    local map=element(31,47,1280,720); map.playerNum=0; map.hideUnvisitedAreas=true; map.pinned=true
    local writes,saves,queued={},{},{}
    map.mapAPI={booleans={HideUnvisited=true,Isometric=true},zoom=18,x=150,y=250,
        getBoolean=function(self,key) return self.booleans[key] end,
        setBoolean=function(self,key,value) assert(type(value)=="boolean"); self.booleans[key]=value; writes[#writes+1]={key,value} end,
        getZoomF=function(self) return self.zoom end,setZoom=function(self,value) self.zoom=value end,
        getCenterWorldX=function(self) return self.x end,getCenterWorldY=function(self) return self.y end,
        centerOn=function(self,x,y) self.x=x; self.y=y end}
    local api=map.mapAPI
    local nativeSave=function(self)
        saves[#saves+1]={hide=api:getBoolean("HideUnvisited"),field=self.hideUnvisitedAreas,isometric=api:getBoolean("Isometric"),zoom=api:getZoomF()}
        return "saved"
    end
    local nativeClose=function(self) assert(self:saveSettings()=="saved"); self:setVisible(false); return "closed" end
    map.saveSettings=nativeSave; map.close=nativeClose
    local detach=UI.attach(map,app); local work=map.children[1]
    work.releaseFocus=function() end; work.updateDialogs=function() end
    local previousMap=ISWorldMap_instance; ISWorldMap_instance=map
    local function queue(expected)
        queued[#queued+1]=api:getBoolean("HideUnvisited")
        assert(queued[#queued]==expected,"the native draw must see the intended reveal value before Lua prerender")
        local count=#writes; map:prerender()
        assert(#writes==count,"Lua prerender must not change native presentation after its draw was queued")
    end
    assert(api:getBoolean("HideUnvisited")==false and map.hideUnvisitedAreas==false,"attachment must apply Full Atlas before the first native draw")
    queue(false); UI.update(app)
    assert(api:getZoomF()==19.25 and api:getBoolean("Isometric")==false)
    for _=1,4 do
        assert(map:close()=="closed")
        local saved=saves[#saves]
        assert(saved.hide==false and saved.field==false,"native save does not persist reveal and must retain Full Atlas")
        assert(saved.isometric==true and saved.zoom==18,"native save must receive the original projection and browse zoom")
        assert(api:getBoolean("Isometric")==false and api:getZoomF()==19.25,"saving must preserve the displayed Atlas projection and navigation zoom")
        assert(api:getBoolean("HideUnvisited")==false and map.hideUnvisitedAreas==false)
        map:setVisible(true); queue(false); UI.update(app)
    end
    assert(map.x==31 and map.y==47 and map.width==1280 and map.height==720 and map.pinned and api.x==150 and api.y==250,"closing and saving must retain map geometry, pin state, and viewport")
    work:setActive(false)
    assert(api:getBoolean("HideUnvisited")==true and map.hideUnvisitedAreas==true and api:getBoolean("Isometric")==true and api:getZoomF()==18)
    queue(true); work:setActive(true); queue(false)
    prefs["map.reveal"]="explored"; UI.update(app); queue(true)
    prefs["map.reveal"]="full"; UI.update(app); queue(false)
    view.capabilities.fullAtlas=false; UI.update(app); queue(true)
    view.capabilities.fullAtlas=true; UI.update(app); queue(false)
    detach(); detach()
    assert(api:getBoolean("HideUnvisited")==true and map.hideUnvisitedAreas==true and api:getBoolean("Isometric")==true and api:getZoomF()==18)
    assert(map.saveSettings==nativeSave and map.close==nativeClose)
    ISWorldMap_instance=previousMap; Workspace.layout=originalLayout
end)

test("presentation restores native false reveal and an absent Lua field without changing native save",function()
    local originalLayout=Workspace.layout; Workspace.layout=function() end
    local prefs=Settings.defaults(); prefs["map.reveal"]="full"; prefs["map.orientation"]="native"
    local _,app=workspace({settings={values=prefs}})
    local map=element(0,0,1280,720); local flags={HideUnvisited=false,Isometric=false}
    map.mapAPI={getBoolean=function(_,key) return flags[key] end,setBoolean=function(_,key,value) assert(type(value)=="boolean"); flags[key]=value end}
    map.saveSettings=function() assert(flags.HideUnvisited==false and flags.Isometric==false); return "saved" end
    local detach=UI.attach(map,app); map.children[1].releaseFocus=function() end
    assert(map.hideUnvisitedAreas==false and map:saveSettings()=="saved")
    detach()
    assert(flags.HideUnvisited==false and flags.Isometric==false and map.hideUnvisitedAreas==nil,"detaching must restore both native and Lua values exactly")
    Workspace.layout=originalLayout
end)

test("modal wheels leave native map zoom unchanged and ordinary map wheels resume after closing",function()
    local originalLayout=Workspace.layout; Workspace.layout=function() end
    local _,app=workspace({settings={values=Settings.defaults()}})
    local map=element(0,0,1280,720); local zoom=10
    local nativeWheel=function(_,delta) zoom=zoom-delta; return true end
    map.onMouseWheel=nativeWheel
    local detach=UI.attach(map,app); local work=map.children[1]; work.releaseFocus=function() end
    assert(map:onMouseWheel(1) and zoom==9,"a bare map wheel must reach native zoom")
    work.sheet={}
    assert(map:onMouseWheel(7) and zoom==9,"a modal wheel must not change the background map")
    work.sheet=nil
    assert(map:onMouseWheel(-1) and zoom==10,"closing a modal must restore native map wheel behavior")
    work.active=false; work.sheet={}
    assert(map:onMouseWheel(1) and zoom==9,"Atlas off must preserve native map wheel behavior")
    detach(); assert(map.onMouseWheel==nativeWheel)
    map.knoxAtlasMini=true
    local detachMini=UI.attach(map,app)
    assert(map.onMouseWheel==nativeWheel and map:onMouseWheel(1) and zoom==8,"the minimap must retain its native wheel callback")
    detachMini(); Workspace.layout=originalLayout
end)

test("empty map space forwards right buttons while sheets and native tools keep their input",function()
    local originalLayout=Workspace.layout; Workspace.layout=function() end
    local _,app=workspace({settings={values=Settings.defaults()},map={floor=0}})
    local map=element(0,0,1280,720); local calls=0; local handled=false; local options={}
    map.mapAPI={uiToWorldX=function(_,x) return x+100 end,uiToWorldY=function(_,_,y) return y+200 end}
    map.getAbsoluteX=function() return 0 end; map.getAbsoluteY=function() return 0 end
    local nativeRight=function(_,x,y) calls=calls+1; assert(x==50 and y==60); return handled end
    map.onRightMouseUp=nativeRight
    local previousContext=ISContextMenu
    ISContextMenu={get=function() return {addOption=function(_,title,work,action,point) options[#options+1]={title=title,work=work,action=action,point=point} end} end}
    local detach=UI.attach(map,app); local work=map.children[1]; work.releaseFocus=function() end
    assert(work:onRightMouseDown()==false and work:onRightMouseUp()==false,"empty workspace must let the native map receive both right-button phases")
    assert(map:onRightMouseUp(50,60) and calls==1 and #options==1)
    assert(options[1].title=="Add Atlas waypoint here" and options[1].point.x==150 and options[1].point.y==260)
    work.sheet={}
    assert(work:onRightMouseDown() and work:onRightMouseUp(),"a sheet must consume background right buttons before native map dispatch")
    work.sheet=nil; handled=true
    assert(map:onRightMouseUp(50,60) and calls==2 and #options==1,"a handled native context must retain priority")
    handled=false; map.symbolsUI={currentTool={}}
    assert(map:onRightMouseUp(50,60)==false and calls==3 and #options==1,"an active native drawing tool must not gain an Atlas menu")
    map.symbolsUI=nil; work.active=false
    assert(map:onRightMouseUp(50,60)==false and calls==4 and #options==1,"Atlas off must not add a map context option")
    detach(); assert(map.onRightMouseUp==nativeRight)
    ISContextMenu=previousContext; Workspace.layout=originalLayout
end)

test("reviewed JSON copies exactly and each repeated export reopens its review",function()
    local text='{"schema":1,"kind":"plan","name":"Home","point":{"x":10818.5,"y":9436.5}}'
    local view={exportText=text,settings={values=Settings.defaults()}}
    local work,app,detach=exportWorkspace(view)
    local copied,copies=nil,0
    Clipboard={setClipboard=function(value) copied=value; copies=copies+1 end}
    UI.update(app)
    assert(work.dialog.title=="Exported JSON" and field(work,"json").readOnly)
    assert(activate(work,"Copy JSON")==false and copied==text and copies==1,"the native clipboard action must receive the exact reviewed JSON")
    assert(work.status=="JSON copied to the clipboard.")
    local first=work.dialog
    UI.update(app); assert(work.dialog==first and copies==1,"a view refresh must not reopen or recopy the export")
    assert(work:send({type="export",kind="plan",target="draft"}))
    UI.update(app)
    assert(work.dialog~=first and field(work,"json").value==text,"a repeated request must reopen identical exported data")
    assert(activate(work,"Copy JSON")==false and copied==text and copies==2)
    local second=work.dialog
    app.dispatch=function() return false,"Export failed" end
    assert(work:send({type="export",kind="plan",target="draft"})==false)
    UI.update(app); assert(work.dialog==second and work.status=="Export failed","a failed export must not reopen stale JSON")
    detach(); Clipboard=nil
end)

test("clipboard failures keep the reviewed JSON available and report the failure",function()
    local work,app,detach=exportWorkspace({exportText='{"schema":1}',settings={values=Settings.defaults()}})
    UI.update(app)
    local review=work.dialog
    for _,clipboard in ipairs({false,{}, {setClipboard=function() error("native clipboard unavailable") end}}) do
        Clipboard=clipboard or nil
        assert(activate(work,"Copy JSON")==false and work.dialog==review)
        assert(work.status=="Could not copy JSON to the clipboard.","copy failure must reach the player without closing the review")
    end
    detach(); Clipboard=nil
end)

test("opening preferences choose driving guidance and controller focus only when requested",function()
    local oldPlayer=getSpecificPlayer
    getSpecificPlayer=function() return {getVehicle=function() return {} end} end
    local view={mode="Explore",settings={values=Settings.defaults()}}
    local work,app=workspace(view)
    work.focus=function(self,player) self.focusedPlayer=player end
    work:opened(); assert(app.action==nil and work.focusedPlayer==nil)
    view.settings.values["navigation.drivingFirst"]=true; view.settings.values["controls.controller"]="atlas"
    work:opened(); assert(app.action.type=="setMode" and app.action.mode=="Navigate" and work.focusedPlayer==0)
    getSpecificPlayer=oldPlayer
end)

test("the native Y button panel provides reversible controller entry after opening and backing out",function()
    local originalLayout,originalRelease=Workspace.layout,Workspace.releaseFocus
    Workspace.layout=function() end
    Workspace.releaseFocus=function() end
    local panel=element(600,680,500,48)
    local nativeButton=element(); panel:insertNewLineOfButtons(nativeButton)
    local map=element(0,0,1280,720); map.playerNum=0; map.buttonPanel=panel
    map.mapAPI={x=0,y=0,zoom=18,getCenterWorldX=function(self) return self.x end,getCenterWorldY=function(self) return self.y end,getZoomF=function(self) return self.zoom end,
        centerOn=function(self,x,y) self.x=x; self.y=y end,setZoom=function(self,value) self.zoom=value end}
    map.updateJoypad=function(self) if self.getJoypadFocus then self.getJoypadFocus=false; setJoypadFocus(0,self) end end
    map.onMouseMove=function(self) if self.dragging then self.mapAPI:centerOn(500,500) end end
    map.onMouseWheel=function(self) self.mapAPI.zoom=self.mapAPI.zoom+1 end
    map.onJoypadDown=function(self,key,data) if key==Joypad.YButton then setJoypadFocus(data.player,self.buttonPanel) end end
    ISWorldMap_instance=map
    ISWorldMap={IsAllowed=function() return true end,ShowWorldMap=function() map.getJoypadFocus=true end}
    local view={mode="Navigate",plan={stops={}},settings={values=Settings.defaults()},map={position={x=10,y=20}},execution={status="active"},guidance={}}
    local app={playerNum=0,view=function() return view end,dispatch=function(_,action)
        if action.type=="recenter" then view.settings.values["navigation.follow"]="follow"
        elseif action.type=="navigateBrowse" then view.settings.values["navigation.follow"]="browse" end
        return true
    end}
    local detach=UI.attach(map,app)
    assert(panel.width==588 and #panel.joypadButtonsY[1]==2,"Atlas must be reachable in the native button row")
    assert(UI.open(app))
    local work=getJoypadFocus(0)
    map:updateJoypad()
    assert(getJoypadFocus(0)==work,"the map's delayed native focus must not reclaim focus")
    work:onJoypadDown(Joypad.BButton,JoypadState.players[1]); assert(getJoypadFocus(0)==map)
    map:onJoypadDown(Joypad.YButton,JoypadState.players[1]); assert(getJoypadFocus(0)==panel)
    panel.joypadButtonsY[1][2]:forceClick(); assert(getJoypadFocus(0)==work and work.active)

    now=1000; UI.update(app); assert(map.mapAPI.x==10 and map.mapAPI.y==20)
    view.map.position={x=30,y=40}; now=1200; UI.update(app); assert(map.mapAPI.x==30)
    map.dragging=true; map.dragMoved=true; now=1300; map:onMouseMove(1,0); map.dragging=false
    now=20000; UI.update(app); assert(map.mapAPI.x==500,"zero recenter delay must retain Browse indefinitely")
    app:dispatch({type="recenter"}); now=21000; UI.update(app); assert(map.mapAPI.x==30)
    view.settings.values["navigation.recenterSeconds"]=3
    map.dragging=true; now=22000; map:onMouseMove(1,0); map.dragging=false
    now=24000; UI.update(app); assert(map.mapAPI.x==500,"configured recenter must wait for the full delay")
    now=25000; UI.update(app); assert(map.mapAPI.x==30,"configured recenter must follow again after its delay")
    view.guidance.maneuver={kind="left",distanceTiles=70}; now=26000; UI.update(app); assert(map.mapAPI.zoom>18)
    local closeZoom=map.mapAPI.zoom
    view.guidance.maneuver.distanceTiles=110; now=27000; UI.update(app); assert(map.mapAPI.zoom==closeZoom,"junction zoom must hold through the hysteresis interval")
    view.guidance.maneuver.distanceTiles=150; now=28000; UI.update(app); assert(map.mapAPI.zoom==18)
    view.guidance.maneuver.distanceTiles=70; now=29000; UI.update(app)
    now=30000; map:onMouseWheel(-1); local chosenZoom=map.mapAPI.zoom
    now=35000; UI.update(app); assert(map.mapAPI.zoom==chosenZoom,"manual zoom must temporarily override automatic junction zoom")
    now=41000; UI.update(app); assert(map.mapAPI.zoom>chosenZoom)
    view.execution.status="paused"; UI.update(app); assert(map.mapAPI.zoom==chosenZoom,"ending follow must restore the player's selected zoom")

    detach()
    assert(panel.width==500 and panel.x==600 and #panel.joypadButtonsY[1]==1 and #panel.allJoypadButtons==1,"detaching must restore the native toolbar")
    Workspace.layout=originalLayout; Workspace.releaseFocus=originalRelease
    ISWorldMap_instance=nil
end)

local function renderableWorkspace(view)
    local work=workspace(view); work.width=1280; work.height=720; work.map=element()
    for _,name in ipairs({"header","left","right","tray","guidance","list","routeList","search","filterButton","suggestButton","scopeChip","pagePrev","pageNext","pageSelect","allSelect","inspectButton","resultCount","selectionLabel","selectionMore"}) do work[name]=element() end
    local function controls(widths)
        local out={}
        for _,width in ipairs(widths) do local control=element(0,0,width,28); control.atlasWidth=width; control.atlasTitle="Control"; out[#out+1]=control end
        return out
    end
    work.headerButtons=controls({80,80,80,80,78,78,90})
    work.facetButtons=controls({140,108,108,108,108,108});work.facetButtons[1]=work.scopeChip;work.scopeChip.atlasWidth=140
    work.selectionButtons=controls({164,164,164,164})
    work.routeTools=controls({70,80,66,85,98,66,66,70})
    work.guidanceButtons=controls({98,84,84,110}); work.muteButton=work.guidanceButtons[3]
    return work
end

local function formWorkspace(view)
    local work,app=renderableWorkspace(view)
    work.form=Workspace.form; work.width=400; work.height=360; work.children={}; work.status=""
    return work,work.app
end

local function nativeSmallFont()
    -- Measured 42.22.2 media/fonts/EN/2x/zomboidSmall.fnt, SHA-256 5ab7404ee2a1fbd205873dc4e7d33c21d20556315ba0337d5e44018355a5985f.
    local advances={4,5,7,11,10,15,12,4,5,5,9,10,5,5,5,7,10,10,10,10,10,10,10,10,10,10,5,5,10,10,10,8,15,11,11,11,12,9,9,12,13,6,5,11,9,16,13,13,10,13,11,9,10,13,11,16,11,10,10,5,7,5,10,7,5,10,10,8,10,10,6,10,11,5,5,10,5,16,11,10,10,10,7,8,7,11,9,14,9,9,8,6,9,6,10}
    local widths={2,4,6,11,9,14,13,3,5,5,9,9,4,6,4,7,9,6,9,9,10,9,9,10,9,9,4,4,9,9,9,8,14,12,10,10,11,8,8,11,11,6,6,10,8,14,12,13,9,13,10,9,10,11,11,17,11,11,10,5,7,5,9,8,5,9,9,8,9,9,8,9,9,3,6,9,3,15,9,10,9,9,7,8,7,9,10,14,10,10,8,7,3,6,9}
    local function measure(text)
        local width=0
        for i=1,#text do
            local index=text:byte(i)-31
            width=width+(i==#text and widths[index] or advances[index])
        end
        return width
    end
    return {MeasureStringX=function(_,_,text) return measure(text) end,getFontHeight=function() return 26 end},measure
end

test("native font diagnostics remain below overlapping filter sheets and recover after closing",function()
    local originalManager=getTextManager
    local manager,measure=nativeSmallFont()
    getTextManager=function() return manager end
    assert(measure("Background jobs 5 | Completed 130 | Failed 2")==368,"the fixed native font oracle must reproduce the reviewed glyph width")
    local prefs=Settings.defaults(); prefs["performance.diagnostics"]=true
    local view={revision=1,status="Source ready",mode="Explore",settings={values=prefs},results={rows={}},
        diagnostics={jobs={queued={{},{},{},{},{}},completed=130,failed=2}}}
    local _,app=workspace(view)
    local map=element(0,0,1280,720)
    local originalLayout=Workspace.layout; Workspace.layout=function() end
    local detach=UI.attach(map,app); Workspace.layout=originalLayout
    local work=map.children[1]; work:createChildren(); work.releaseFocus=function() end; work:layout(); work:prerender()
    local events={}
    local function record(panel,kind,text,x,y,width,height)
        local px,py=x or 0,y or 0
        local parent=panel
        while parent and parent~=work do px=px+parent.x; py=py+parent.y; parent=parent.parent end
        events[#events+1]={kind=kind,text=text,x=px,y=py,width=width or measure(text),height=height or 26}
    end
    work.drawText=function(panel,text,x,y) record(panel,"text",text,x,y) end
    work.header.drawText=function(panel,text,x,y) record(panel,"text",text,x,y) end
    local function frame()
        events={}; work:prerender()
        local function render(panel)
            if panel.visible==false then return end
            if panel==work.sheet then record(panel,"sheet",nil,0,0,panel.width,panel.height) end
            if work.sheet and panel.parent==work.sheet.body and panel.name then record(panel,"description",panel.name,0,0) end
            if work.sheet and panel.parent==work.sheet and panel.name then record(panel,"sheetTitle",panel.name,0,0) end
            for _,child in ipairs(panel.children or {}) do render(child) end
            panel:render()
        end
        render(work)
    end
    local function intersects(a,b)
        return a.x<b.x+b.width and b.x<a.x+a.width and a.y<b.y+b.height and b.y<a.y+a.height
    end
    for _=1,2 do
        work:showFilters(); work.sheet.body.clearStencilRect=function() end; frame()
        local sheet,diagnostics,descriptions,title
        for index,event in ipairs(events) do
            if event.kind=="sheet" then sheet=event; sheet.index=index
            elseif event.kind=="description" then descriptions=descriptions or {}; descriptions[#descriptions+1]=event
            elseif event.kind=="sheetTitle" then title=event
            elseif event.text=="Background jobs 5 | Completed 130 | Failed 2" then diagnostics=event; diagnostics.index=index end
        end
        assert(sheet and diagnostics and descriptions and #descriptions>1,"the fixture must exercise actual filter controls and visible diagnostics")
        assert(sheet.x==320 and sheet.y==146 and sheet.width==640 and sheet.height==524,"the sheet must fit below the independently measured native pause rectangle")
        assert(diagnostics.x==24 and diagnostics.y==170 and diagnostics.width==368 and diagnostics.height==26,"native font counters must reproduce the reviewed overlapping rectangle")
        assert(title and intersects(diagnostics,sheet) and intersects(diagnostics,title),"the regression must exercise overlapping sheet title text rather than disjoint controls")
        assert(diagnostics.index<sheet.index,"the filter sheet must paint over diagnostics at every intersecting glyph")
        work:closeSheet(); frame()
        local found=0
        for _,event in ipairs(events) do if event.text=="Background jobs 5 | Completed 130 | Failed 2" then found=found+1 end end
        assert(found==1,"closing and reopening a modal must retain the complete diagnostics exactly once")
    end
    detach(); getTextManager=originalManager
end)

test("native pause geometry leaves Atlas controls and scroll sheets usable without changing the query or map",function()
    local originalManager,originalPaused,originalUIManager=getTextManager,isGamePaused,UIManager
    local manager=nativeSmallFont(); getTextManager=function() return manager end
    UIManager={setShowPausedMessage=function() error("Atlas must preserve the native pause label") end}
    local function intersects(a,b)
        return a.x<b.x+b.width and b.x<a.x+a.width and a.y<b.y+b.height and b.y<a.y+a.height
    end
    local function rectangle(control)
        return {x=control:getAbsoluteX(),y=control:getAbsoluteY(),width=control.width,height=control.height}
    end
    local function geometry(work)
        local out={work.header.width,work.header.height,work.left.y,work.left.height}
        for _,control in ipairs(work.header.children) do
            out[#out+1]=control.x;out[#out+1]=control.y;out[#out+1]=control.width;out[#out+1]=control.height
        end
        return table.concat(out,",")
    end
    for _,size in ipairs({{1280,720,559,101},{1920,1080,879,161},{3440,1440,1639,221}}) do
        fixtureScreenWidth,fixtureScreenHeight=size[1],size[2]
        local native={x=size[3],y=size[4],width=162,height=39}
        for _,offset in ipairs({{0,0},{31,47},{400,0,880}}) do
            for _,symbols in ipairs({false,true}) do
                for _,diagnostics in ipairs({false,true}) do
                    local prefs=Settings.defaults();prefs["performance.diagnostics"]=diagnostics
                    local scope={kind="area",center={x=100,y=200,z=1,mapId="fixture"},radius=100}
                    local view={revision=1,status="Source ready",mode="Explore",settings={values=prefs},results={rows={}},effectiveQueryScope=scope,
                        diagnostics={jobs={queued={{},{},{},{},{}},completed=130,failed=2}}}
                    local _,app=workspace(view)
                    local mapWidth=offset[3] or size[1]
                    local map=element(offset[1],offset[2],mapWidth,size[2]);map.pinned=true
                    if symbols then map.symbolsUI=element(size[1]-378,10,368,666);map.symbolsUI.isVisible=function() return true end end
                    local originalLayout=Workspace.layout;Workspace.layout=function() end
                    local detach=UI.attach(map,app);Workspace.layout=originalLayout
                    local work=map.children[1];work:createChildren();work.releaseFocus=function() end
                    work.search:setText("kind = room");work.lastObservedText="kind = room";work:layout();work:prerender()
                    local initial=geometry(work)
                    for _,paused in ipairs({false,true,true,false}) do
                        isGamePaused=function() return paused end
                        work:layout();work:prerender()
                        assert(geometry(work)==initial,"pause transitions and no-op refresh must preserve every header control position")
                        for _,control in ipairs(work.header.children) do
                            assert(not intersects(rectangle(control),native),"native pause label must not cover "..tostring(control.atlasTitle or control.name))
                        end
                        local chips={work.scopeChip}
                        for _,control in ipairs(work.facetButtons) do if control~=work.scopeChip then chips[#chips+1]=control end end
                        for index,control in ipairs(chips) do
                            for other=index+1,#chips do assert(not intersects(rectangle(control),rectangle(chips[other])),"scope and facet controls must keep separate hit areas after native pause wrapping") end
                        end
                        work.filterButton:forceClick()
                        local sheet=work.sheet
                        assert(sheet and not intersects(rectangle(sheet),native),"filter controls must fit below the native pause label")
                        assert(sheet.y>=0 and sheet.y+sheet.height<=work.height-50,"the shortened sheet must remain inside the map")
                        assert(sheet.body:getScrollHeight()>sheet.body.height,"filter fields must retain their existing scroll viewport")
                        work:keyboard(Keyboard.KEY_TAB);work:keyboard(Keyboard.KEY_RETURN)
                        assert(not work.sheet,"the sheet Close action must remain reachable with the keyboard")
                        assert(work.search:getText()=="kind = room" and view.effectiveQueryScope==scope,"layout changes must preserve the exact query and scope")
                    end
                    assert(map.x==offset[1] and map.y==offset[2] and map.width==mapWidth and map.height==size[2] and map.pinned,"pause avoidance must preserve native geometry and pin state")
                    if symbols then assert(map.symbolsUI.x==size[1]-378 and map.symbolsUI.y==10 and map.symbolsUI.width==368 and map.symbolsUI.height==666,"pause avoidance cannot move the native Symbols window") end
                    detach()
                end
            end
        end
    end
    fixtureScreenWidth,fixtureScreenHeight=1280,720
    getTextManager,isGamePaused,UIManager=originalManager,originalPaused,originalUIManager
end)

test("an open filter sheet refits across native screen changes without replacing its draft controls",function()
    local originalManager=getTextManager
    local manager=nativeSmallFont();getTextManager=function() return manager end
    fixtureScreenWidth,fixtureScreenHeight=1280,720
    local scope={kind="area",center={x=100,y=200,z=1,mapId="fixture"},radius=100}
    local selection={entityIds={"kept"},token="same-selection"}
    local view={revision=1,status="Source ready",mode="Explore",settings={values=Settings.defaults()},results={rows={}},effectiveQueryScope=scope,selection=selection}
    local _,app=workspace(view)
    local map=element(0,0,1280,720);map.pinned=true
    map.symbolsUI=element(900,10,368,666);map.symbolsUI.isVisible=function() return true end
    local layout=Workspace.layout;Workspace.layout=function() end
    local detach=UI.attach(map,app);Workspace.layout=layout
    local work=map.children[1];work:createChildren();work.releaseFocus=function() end
    work.search:setText("kind = room");work.lastObservedText="kind = room";work:layout();work:prerender()
    work.filterButton:forceClick()
    local sheet=work.sheet;local text=sheet.controls.text.control;local choice=sheet.controls.operator.control
    text:setText('name = "Retained draft"');text.internalText='name = "Retained native buffer"';text.cursorPosition=7;text.selectionStart=2;text.selectionEnd=6;text:focus()
    choice.selected=3;sheet.body:setYScroll(-64);work.keyboardControl=text;setJoypadFocus(0,sheet)
    local roadEdit={id="held-road-edit"};work.roadEdit=roadEdit
    local function frame(sw,sh,mx,my,keepSize)
        fixtureScreenWidth,fixtureScreenHeight=sw,sh
        map:setX(mx);map:setY(my)
        if not keepSize then map:setWidth(sw-mx);map:setHeight(sh-my) end
        work:prerender()
        local left,top=math.floor(sw/2)-81,math.floor(sh/6)-19
        local sx,sy=sheet:getAbsoluteX(),sheet:getAbsoluteY()
        assert(not (sx<left+162 and sx+sheet.width>left and sy<top+39 and sy+sheet.height>top),"an existing sheet must clear the independently measured native pause rectangle after resize or movement")
        assert(work.sheet==sheet and sheet.controls.text.control==text and sheet.controls.operator.control==choice,"refitting must retain the open sheet and its existing field controls")
        assert(text:getText()=='name = "Retained draft"' and text:getInternalText()=='name = "Retained native buffer"' and text.cursorPosition==7 and text.selectionStart==2 and text.selectionEnd==6,"refitting must retain typed input, native buffer, caret, and text selection")
        assert(choice.selected==3 and text.focused and work.keyboardControl==text and getJoypadFocus(0)==sheet,"refitting must retain choice selection and keyboard and controller ownership")
        assert(sheet.body:getYScroll()==-64 and sheet.body.height>0 and sheet.body.y+sheet.body.height<sheet.actionButtons[1].y,"refitting must retain scroll and keep fields above the reachable footer")
        assert(sheet.y>=0 and sheet.y+sheet.height<=work.height-50 and sheet.actionButtons[1].y+sheet.actionButtons[1].height<=sheet.height,"sheet and footer must fit inside the resized map")
        assert(work.search:getText()=="kind = room" and view.effectiveQueryScope==scope and view.selection==selection and map.pinned and work.roadEdit==roadEdit,"refitting must preserve query, scope, selection, native pin, and modal state")
        assert(map.symbolsUI.x==900 and map.symbolsUI.y==10 and map.symbolsUI.width==368 and map.symbolsUI.height==666,"refitting cannot move the native Symbols window")
        local geometry=table.concat({sheet.x,sheet.y,sheet.width,sheet.height,sheet.body.height,sheet.body:getYScroll()},",")
        work:prerender();work:layout();work:prerender()
        assert(geometry==table.concat({sheet.x,sheet.y,sheet.width,sheet.height,sheet.body.height,sheet.body:getYScroll()},","),"no-op frames and explicit layout must keep the fitted sheet stable")
    end
    frame(1280,720,0,0)
    frame(1280,720,31,47,true);assert(sheet.x==320 and sheet.y==99 and sheet.height==571,"parent movement alone must refit against the new local native obstacle")
    frame(1280,720,0,0)
    frame(1920,1080,0,0);assert(sheet.x==640 and sheet.y==206 and sheet.width==640 and sheet.height==824,"the retained sheet must match native 1080p obstacle placement")
    frame(1280,720,0,0);assert(sheet.x==320 and sheet.y==146 and sheet.width==640 and sheet.height==524,"the retained sheet must return to its native 720p geometry")
    frame(1280,720,31,47);frame(1920,1080,286,0);frame(1280,720,0,0)
    work.keyboardControl=sheet.allJoypadButtons[1];work:keyboard(Keyboard.KEY_RETURN)
    assert(work.sheet==nil,"Close must still work after repeated retained-sheet refits")
    detach();fixtureScreenWidth,fixtureScreenHeight=1280,720;getTextManager=originalManager
end)

test("diagnostics reflow on native text width growth and shrink without invalidating unchanged frames",function()
    local originalManager=getTextManager
    -- Measured 42.22.2 media/fonts/EN/1x/zomboidSmall.fnt, SHA-256 6f49fd5dea0f6621eccbb171283b5b1b8877950ba5279fd0391ae1d5b5f0ed41.
    local advances={3,3,5,8,7,11,9,3,4,4,7,7,3,4,3,5,7,7,7,7,7,7,7,7,7,7,3,3,7,7,7,6,11,8,8,8,9,7,6,9,9,4,4,8,7,11,10,10,7,10,8,7,7,9,8,12,8,7,7,4,5,4,7,5,4,7,8,6,8,7,4,8,8,3,3,7,3,12,8,7,8,8,5,6,5,8,7,10,7,7,6,5,7,5,7}
    local widths={2,3,5,8,7,11,10,2,4,4,7,7,3,4,3,5,7,5,7,7,8,7,7,7,7,7,3,3,7,7,7,6,11,9,7,8,8,6,6,8,8,5,5,8,6,10,8,9,7,9,7,7,8,8,9,13,8,9,7,4,5,4,7,6,4,7,7,6,7,7,6,7,7,3,4,7,3,11,7,8,7,7,5,6,5,7,8,11,7,8,6,5,2,5,7}
    local function measure(text)
        local width=0
        for i=1,#text do local index=text:byte(i)-31;width=width+(i==#text and widths[index] or advances[index]) end
        return width
    end
    getTextManager=function() return {MeasureStringX=function(_,_,text) return measure(text) end,getFontHeight=function() return 19 end} end
    assert(measure("Background jobs 0 | Completed 0 | Failed 0")==254 and measure("Background jobs 0 | Completed 130 | Failed 2")==268,"the independent native font values must reproduce same-height width growth")
    fixtureScreenWidth,fixtureScreenHeight=1280,720
    local prefs=Settings.defaults();prefs["performance.diagnostics"]=true
    local view={revision=1,status="Ready",mode="Explore",settings={values=prefs},results={rows={}},diagnostics={jobs={queued={},completed=0,failed=0}}}
    local _,app=workspace(view)
    local map=element(286,0,994,720);map.pinned=true
    local layout=Workspace.layout;Workspace.layout=function() end
    local detach=UI.attach(map,app);Workspace.layout=layout
    local work=map.children[1];work:createChildren();work.releaseFocus=function() end;work:layout();work:prerender()
    work.search:setText("kind = room");work.lastObservedText="kind = room"
    local function diagnostic()
        return work.header:getAbsoluteX()+12,work.header:getAbsoluteY()+work.header.height-work.diagnosticsHeight-4,measure(work.diagnosticLines[1]),work.diagnosticsHeight
    end
    local x,y,width,height=diagnostic()
    assert(x==310 and y==118 and width==254 and height==23,"the narrow line must begin clear of the native pause rectangle at 577,106,127,29")
    local layouts=0
    work.layout=function(self) layouts=layouts+1;return layout(self) end
    view.diagnostics.jobs.completed=130;view.diagnostics.jobs.failed=2;work:prerender()
    x,y,width,height=diagnostic()
    assert(x==310 and y==141 and width==268 and height==23 and layouts==1,"same-height growth must move all diagnostic glyphs below the native pause rectangle")
    work:prerender();view.revision=view.revision+1;work:prerender()
    assert(layouts==1,"unchanged measured inputs and an unrelated revision must not reflow the header")
    view.diagnostics.jobs.completed=0;view.diagnostics.jobs.failed=0;work:prerender()
    x,y,width,height=diagnostic()
    assert(x==310 and y==118 and width==254 and height==23 and layouts==2,"same-height shrink must restore the clear original row")
    work:prerender();assert(layouts==2 and work.search:getText()=="kind = room" and map.x==286 and map.y==0 and map.pinned,"no-op frames must retain the query and native map state")
    detach();getTextManager=originalManager
end)

test("diagnostics wrap within the Atlas header without covering native controls or changing their actions",function()
    local originalManager=getTextManager
    local cases={{1920,1080,20,10},{3440,1440,20,10},{1920,1080,32,17},{1280,720,24,13},{640,720,24,13}}
    local function intersects(a,b)
        return a.x<b.x+b.width and b.x<a.x+a.width and a.y<b.y+b.height and b.y<a.y+a.height
    end
    for _,size in ipairs(cases) do
        getTextManager=function() return {MeasureStringX=function(_,_,text) return #text*size[4] end,getFontHeight=function() return size[3] end} end
        for _,symbols in ipairs({false,true}) do
            for _,widths in ipairs({{220,250},{480,520}}) do
                local prefs=Settings.defaults(); prefs["map.panelWidth"]=widths[1]; prefs["map.inspectorWidth"]=widths[2]
                local view={revision=1,status="Source ready",mode="Explore",settings={values=prefs},results={rows={}},
                    diagnostics={jobs={queued={{},{},{},{},{}},completed=130,failed=2}}}
                local _,app=workspace(view)
                local map=element(31,47,size[1],size[2]); map.pinned=true
                local panel=element(size[1]-562,size[2]-58,552,48); map.buttonPanel=panel
                local calls=0
                local close=ISButton:new(504,0,48,48,"Close",map,function() calls=calls+1 end)
                panel:addChild(close); panel:insertNewLineOfButtons(close)
                map.symbolsUI=element(size[1]-376,10,366,size[2]-80)
                map.symbolsUI.isVisible=function() return symbols end
                local originalLayout=Workspace.layout; Workspace.layout=function() end
                local detach=UI.attach(map,app); Workspace.layout=originalLayout
                local work=map.children[1]; work:createChildren(); work.releaseFocus=function() end; work:layout()
                local native={x=panel.x,y=panel.y,width=panel.width,height=panel.height,onclick=close.onclick}
                local drawn={}
                work.drawText=function(_,text,x,y) drawn[#drawn+1]={text=text,x=x,y=y,width=#text*size[4],height=size[3]} end
                work.header.drawText=function(_,text,x,y) work:drawText(text,work.header.x+x,work.header.y+y) end
                local function frame()
                    drawn={}; work:prerender()
                    if work.header.visible~=false then work.header:render() end
                    work:render()
                    assert(panel.x==native.x and panel.y==native.y and panel.width==native.width and panel.height==native.height and close.onclick==native.onclick,"diagnostics cannot move or replace native controls")
                    assert(map.x==31 and map.y==47 and map.width==size[1] and map.height==size[2] and map.pinned,"diagnostics must preserve map geometry and pin state")
                end
                frame(); assert(#drawn==1 and drawn[1].text=="Source ready","disabled diagnostics retain the source and user status")
                local initialHeaderHeight=work.header.height
                prefs["performance.diagnostics"]=true; view.revision=2; frame()
                local text={}
                local obstacles={panel,work.left,work.right,work.tray}
                if symbols then obstacles[#obstacles+1]=map.symbolsUI end
                for _,control in ipairs(work.header.children) do obstacles[#obstacles+1]={x=work.header.x+control.x,y=work.header.y+control.y,width=control.width,height=control.height} end
                for i=1,#drawn-1 do
                    local row=drawn[i]; text[#text+1]=row.text
                    assert(row.x>=work.header.x and row.x+row.width<=work.header.x+work.header.width and row.y>=work.header.y and row.y+row.height<=work.header.y+work.header.height,"every diagnostic glyph must fit inside the painted header")
                    for _,obstacle in ipairs(obstacles) do assert(not intersects(row,obstacle),"diagnostics must not obstruct native or Atlas controls") end
                end
                assert(table.concat(text," ")=="Background jobs 5 | Completed 130 | Failed 2","all independently supplied counts must remain readable without truncation")
                local diagnosticHeight=work.header.height
                frame(); assert(work.header.height==diagnosticHeight,"no-op refresh cannot grow the header")
                view.diagnostics.jobs.completed=987654321; view.diagnostics.jobs.failed=123456789; view.revision=3; frame()
                text={}; for i=1,#drawn-1 do text[#text+1]=drawn[i].text end
                assert(table.concat(text," ")=="Background jobs 5 | Completed 987654321 | Failed 123456789","changing counts must reflow without losing the failure count")
                view.mode="Navigate"; view.revision=4; frame()
                assert(not work.tray.visible and not work.left.visible and not work.right.visible and #drawn>1,"diagnostics remain available with the navigation tray hidden")
                map.symbolsUI.currentTool={}; UI.update(app); frame(); assert(#drawn==1,"native note tools retain their uncluttered input area")
                map.symbolsUI.currentTool=nil; UI.update(app)
                prefs["performance.diagnostics"]=false; view.revision=5; frame()
                assert(#drawn==1 and work.header.height==initialHeaderHeight,"disabling diagnostics must restore the ordinary layout")
                close:forceClick(); assert(calls==1,"native button actions remain usable after diagnostic layout changes")
                work:setActive(false); frame(); assert(#drawn==0,"Atlas off must not draw diagnostic or status text")
                detach(); assert(close.onclick==native.onclick and panel.x==size[1]-562 and panel.width==552)
            end
        end
    end
    getTextManager=originalManager
end)

test("guidance, route legs, alternatives, and previews share selected distance presentation",function()
    local leg={id="leg-a",fromStopId="origin",toStopId="a",distanceTiles=1609.344,edges={}}
    local view={mode="Plan",plan={name="Unit route",stops={{id="a"}},calculation={legs={leg},distanceTiles=1609.344,alternatives={{distanceTiles=1609.344}}}},
        guidance={maneuver={kind="left",distanceTiles=1609.344},remainingDistanceTiles=1609.344},
        settings={values=Settings.defaults()},capabilities={distanceConversion=true}}
    local work=renderableWorkspace(view)
    local oldPrerender=ISPanelJoypad.prerender;ISPanelJoypad.prerender=function() end
    work.setStencilRect=function() end;work.clearStencilRect=function() end
    for _,row in ipairs({{"tiles","1609 tiles"},{"metric","1.6 km"},{"imperial","1.0 mi"}}) do
        view.settings.values["navigation.units"]=row[1]
        local drawn={};work.drawText=function(_,text) drawn[#drawn+1]=text end
        work:drawGuidance(work);assert(drawn[2]==row[2],"Compact and full-map guidance must use the selected distance")
        work:showNavigation();assert(work.dialog.description:find("Remaining distance "..row[2],1,true))
        work:editLeg({leg=leg});assert(work.dialog.description:find("Distance "..row[2],1,true))
        local alternatives;work.browser=function(_,_,rows) alternatives=rows end
        work:showAlternatives();assert(alternatives[1].subtitle:find(row[2],1,true))
        view.preview={status="ready",calculation={distanceTiles=3218.688},plan=view.plan}
        work:previewActions();assert(work.dialog.description:find("Distance "..row[2].." > ",1,true))
        view.preview=nil;work:sync();assert(work.routeList.rows[1].subtitle:find(row[2],1,true))
    end
    view.capabilities.distanceConversion=false
    local drawn={};work.drawText=function(_,text) drawn[#drawn+1]=text end
    work:drawGuidance(work);assert(drawn[2]=="1609 tiles","Unknown builds cannot silently adopt a physical conversion")
    view.guidance.maneuver.distanceTiles=nil;drawn={};work:drawGuidance(work)
    assert(drawn[2]=="Distance unavailable","An unknown maneuver distance cannot become zero")
    assert(leg.distanceTiles==1609.344 and view.plan.calculation.distanceTiles==1609.344,"Presentation must not mutate route distances")
    ISPanelJoypad.prerender=oldPrerender
end)

test("nested browser editors transfer controller focus before panel callbacks catch up",function()
    local oldState,oldSet,oldA=JoypadState,setJoypadFocus,Joypad.AButton
    local work,app=formWorkspace({settings={values=Settings.defaults()}}); work.active=true
    local data={player=0,focus=work,lastfocus=work}; work.joyfocus=data
    Joypad.AButton=3; JoypadState={players={data}}
    setJoypadFocus=function(player,control) JoypadState.players[player+1].focus=control end
    local function frame()
        if data.lastfocus then data.lastfocus.joyfocus=nil end
        if data.focus then data.focus.joyfocus=data end
        data.lastfocus=data.focus
    end
    local function enterFirstSetting()
        local sheet=work.sheet; local list
        for _,child in ipairs(sheet.body.children) do if child.kind=="browser" then list=child end end
        assert(list and list.rows[1].spec.key=="map.reveal")
        frame(); assert(list:onJoypadDownInParent(Joypad.AButton,data)); frame()
        data.focus:onJoypadDown(Joypad.AButton,data)
        assert(work.sheet~=sheet and work.sheet.controls.value.field.label=="Map knowledge")
        assert(data.focus==work.sheet,"the next controller input must reach the new editor instead of the workspace")
        assert(work.joyfocus==nil and list.joyfocus==data,"native gain/loss callbacks have not run during list activation")
        frame()
        return work.sheet
    end
    work:showSettings(); local editor=enterFirstSetting()
    data.focus:onJoypadDown(Joypad.BButton,data)
    assert(work.sheet==nil and data.focus==work and app.action==nil,"B cancels the nested edit without changing a setting")
    frame(); work:showSettings(); editor=enterFirstSetting()
    editor.actionButtons[3]:forceClick()
    assert(work.sheet~=editor and work.sheet.search and data.focus==work.sheet,"Back must hand input to the replacement settings browser")
    editor=enterFirstSetting(); editor.controls.value.control.selected=2
    editor.actionButtons[1]:forceClick()
    assert(app.action.type=="setSetting" and app.action.key=="map.reveal" and app.action.value=="full")
    assert(work.sheet==nil and data.focus==work,"Apply returns controller input to the workspace")
    local nativeKeyboard=element(); setJoypadFocus(0,nativeKeyboard)
    work.joyfocus=data; work:showSettings()
    assert(data.focus==nativeKeyboard,"a delayed Atlas callback cannot take input from the native keyboard")
    work:closeSheet(); assert(data.focus==nativeKeyboard)
    JoypadState,setJoypadFocus,Joypad.AButton=oldState,oldSet,oldA
end)

test("asynchronous selection sheets keep controller ownership through ready show and done",function()
    local oldState,oldSet=JoypadState,setJoypadFocus
    local view={selection={entityIds={"waypoint:camp"}},settings={values=Settings.defaults()}}
    local work,app=formWorkspace(view); work.active=true
    local data={player=0,focus=work}; JoypadState={players={data}}
    setJoypadFocus=function(player,control) JoypadState.players[player+1].focus=control end
    assert(work:prepareLocations("showSelection"))
    local preparing=work.sheet; preparing.joyfocus=data
    assert(data.focus==preparing and app.action.type=="prepareSelectionDetails")
    view.selection.details={requestId=app.action.requestId,status="ready",contextToken="held-selection",rows={{id="waypoint:camp",name="Camp",point={x=1,y=2,z=0}}}}
    work:selectionDetails(view); local ready=work.sheet
    assert(ready~=preparing and data.focus==ready and ready.actionButtons[1].title=="Show this batch")
    ready.actionButtons[1]:forceClick(); local complete=work.sheet
    assert(app.action.type=="showSelection" and app.action.ids[1]=="waypoint:camp" and app.action.selectionContextToken=="held-selection")
    assert(complete~=ready and data.focus==complete and complete.actionButtons[1].title=="Done")
    complete.actionButtons[1]:forceClick()
    assert(work.sheet==nil and data.focus==work and view.execution==nil and view.guidance==nil,"Show and Done preserve workspace control without starting guidance")
    JoypadState,setJoypadFocus=oldState,oldSet
end)

local function renderedFeedback(sheet)
    local drawn={}
    sheet.drawText=function(_,text,x,y,r,g,b,a,font) drawn[#drawn+1]={text=text,x=x,y=y,font=font} end
    sheet:render()
    return drawn
end

test("rejected waypoint values and inline feedback survive unrelated view updates",function()
    local view={status="A trip is pending",map={position={x=100,y=200,z=0}},settings={values=Settings.defaults()}}
    local work,app=formWorkspace(view)
    local created={}
    app.dispatch=function(_,action)
        assert(#renderedFeedback(work.sheet)==0,"retry must clear the previous error before invoking the action")
        if action.point.z==100 then return false,"Enter finite world coordinates and a floor from -32 to 64" end
        created[#created+1]=action
        return true
    end
    work:waypoint()
    local sheet=work.sheet
    local entered={name="Roof camp",note="Keep the entered note",x="10614.5",y="9813.25",z="100",tags="fuel,overnight",collection="Supply runs"}
    for key,value in pairs(entered) do sheet.controls[key].control:setText(value) end
    sheet.body:setYScroll(-90)
    sheet.actionButtons[1]:forceClick()
    assert(work.sheet==sheet and #created==0,"a rejected waypoint must keep the original form open without creating a record")
    local drawn=renderedFeedback(sheet)
    assert(#drawn==2 and drawn[1].text.." "..drawn[2].text=="Enter finite world coordinates and a floor from -32 to 64")
    assert(drawn[1].y>=sheet.body.y+sheet.body.height and drawn[2].y+16<sheet.actionButtons[1].y,"inline feedback must fit between the scroll body and actions")
    assert(sheet.body.height>0 and sheet.body:getScrollHeight()>sheet.body.height,"a short form must retain a usable scroll viewport")
    work:sync()
    assert(work.status=="A trip is pending" and work.sheet==sheet and #renderedFeedback(sheet)==2,"routine view status cannot erase the form error")
    for key,value in pairs(entered) do assert(sheet.controls[key].control:getText()==value,"validation must retain the entered "..key) end
    assert(sheet.body:getYScroll()==-90,"validation and view refresh cannot reset the player's scroll position")
    sheet.controls.z.control:setText("2")
    sheet.actionButtons[1]:forceClick()
    assert(work.sheet==nil and sheet.visible==false and #created==1 and created[1].point.z==2 and created[1].name=="Roof camp","a corrected retry must create exactly one waypoint and close the form")
    work:waypoint()
    assert(#renderedFeedback(work.sheet)==0,"a new form must not inherit the previous error")
    work:closeSheet()
end)

test("local validation stays visible on repeated retries and cancel discards its feedback",function()
    local work,app=formWorkspace({map={position={x=100,y=200,z=0}}})
    local calls=0
    app.dispatch=function() calls=calls+1; return true end
    work:waypoint()
    local sheet=work.sheet
    sheet.controls.name.control:setText("Keep my name")
    sheet.controls.x.control:setText("")
    for _=1,2 do
        sheet.actionButtons[1]:forceClick()
        local drawn=renderedFeedback(sheet)
        assert(work.sheet==sheet and #drawn==1 and drawn[1].text=="Enter valid coordinates.","a local rejection must render even when it repeats the same status text")
        assert(sheet.controls.name.control:getText()=="Keep my name" and sheet.controls.x.control:getText()=="" and calls==0)
    end
    sheet.actionButtons[2]:forceClick()
    assert(work.sheet==nil and sheet.visible==false and calls==0,"Cancel must close the rejected form without dispatching")
    work:waypoint()
    assert(#renderedFeedback(work.sheet)==0,"cancelled validation cannot leak into the next form")
    work:closeSheet()
end)

test("returned errors render locally and replaced sheets cannot receive old action feedback",function()
    local work=formWorkspace({})
    work.status="Background work is pending"
    work:form("First",{},{{label="Try",run=function() return false,"Choose a destination before saving." end}})
    local sheet=work.sheet
    sheet.actionButtons[1]:forceClick()
    local drawn=renderedFeedback(sheet)
    assert(#drawn==1 and drawn[1].text=="Choose a destination before saving." and work.status=="Background work is pending")
    for _,result in ipairs({false,true}) do
        work:form("Original",{},{{label="Continue",run=function()
            work:form("Replacement",{},{{label="Close",run=function() end}})
            return result,"An error belonging to the original form."
        end}})
        local original=work.sheet
        original.actionButtons[1]:forceClick()
        assert(work.sheet~=original and work.sheet~=nil and original.visible==false,"opening another sheet must retain that replacement for either action result")
        assert(#renderedFeedback(work.sheet)==0,"an old action cannot paint its error onto a replacement sheet")
    end
    work:closeSheet()
end)

test("inspector controls fit at 250 pixels and width changes apply on the next view update",function()
    local view={mode="Plan",plan={name="Fixture",stops={},roads={}},settings={values=Settings.defaults()}}
    view.settings.values["map.inspectorWidth"]=250
    local work=renderableWorkspace(view)
    work:sync()
    assert(work.right.width==250)
    for _,control in ipairs(work.routeTools) do assert(control.x>=0 and control.x+control.width<=250,"a route action is clipped by the narrow inspector") end
    assert(work.routeList.y>=work.routeTools[4].y+work.routeTools[4].height,"wrapped Start must not overlap route rows")
    view.settings.values["map.inspectorWidth"]=330; work:sync()
    assert(work.right.width==330,"an inspector width setting must apply without resizing the game window")
end)

test("revisit percentages consume prospectively qualified Learning forecasts",function()
    local unqualified
    local memory=Fixture.calibratedMemory(function(value) unqualified=value end, {estimateDisplay="validated_percent"})
    assert(unqualified.probability==nil,"sparse prospective coverage must withhold a percentage")
    local result=Fixture.accept(memory,Fixture.fullSample({visible=true,scopeId="private-fixture-world",
        locator={id="ui-qualified",x=5000,y=200,z=0,objectIndex=1,containerIndex=0,objectType="crate",sprite="fixture-crate",generation="one"},
        identityQuality="verified",origin="natural",containerKind="fixture",containerClass="crate",buildingId="B",
        gameHours=625,sessionMs=625*3600000,sessionId="fixture-session",inspectionId="qualified",
        sync="verified",settled=true,counts={A=1},countSemanticsVerified=true}))
    local forecast=result.forecasts["6_24h"]
    assert(forecast.probability==0.5 and forecast.status=="estimated","balanced training and held-out outcomes must produce the actual qualified producer contract")
    local view={mode="Memory",settings={values=Settings.defaults()},inspector={id="crate",properties={memoryId="crate",forecasts={tools=forecast}}}}
    local work=renderableWorkspace(view)
    work:sync(); assert(not work.inspectorText:find("50%",1,true),"qualitative mode cannot display a percentage")
    view.settings.values["respawn.display"]="validated_percent"
    work:sync(); assert(work.inspectorText:find("50%",1,true))
    view.inspector.properties.forecasts.tools=unqualified
    work:sync(); assert(not work.inspectorText:find("50%",1,true),"the preference cannot invent a probability withheld by Learning")
end)

test("compact guidance remains available without creating a world map and detaches cleanly",function()
    local managed={}
    Element.addToUIManager=function(self) managed[self]=true end
    Element.removeFromUIManager=function(self) managed[self]=nil end
    local keyHandler
    Events={OnKeyPressed={Add=function(handler) keyHandler=handler end,Remove=function(handler) if keyHandler==handler then keyHandler=nil end end}}
    getPlayerScreenWidth=function() return 1280 end
    getPlayerScreenHeight=function() return 720 end
    getPlayerScreenLeft=function() return 0 end
    getPlayerScreenTop=function() return 0 end
    ISWorldMap.IsAllowed=function() return false end
    ISWorldMap.ShowWorldMap=function() error("compact guidance must not create a map") end
    local view={plan={stops={{id="a"}}},execution={status="active",reached={}},guidance={},settings={values=Settings.defaults()},capabilities={guidanceSound=true}}
    local app={playerNum=0,view=function() return view end,dispatch=function(self,action) self.action=action; return true end}
    local detach=UI.install(app)
    local panel; for candidate in pairs(managed) do panel=candidate; break end
    assert(panel and panel.visible and keyHandler,"an active trip must retain a compact native panel outside the map")
    panel.children[1]:forceClick(); assert(app.action.type=="recenter")
    panel.children[3]:forceClick(); assert(app.action.type=="setSetting" and app.action.key=="navigation.sound")
    app.action=nil; panel.children[4]:forceClick(); assert(app.action==nil,"the Atlas button must honor native map permissions")
    view.settings.values["navigation.compact"]=false; UI.update(app); assert(panel.visible==false)
    detach(); local remaining=0; for _ in pairs(managed) do remaining=remaining+1 end
    assert(remaining==0 and keyHandler==nil,"detaching must remove the compact panel and key handler")
end)


test("guidance measures every native text row above its fixed actions and scrolls overflow locally",function()
    local originalManager,originalText,originalPre=getTextManager,getTextOrNull,ISPanelJoypad.prerender
    local originalOpen=UI.open
    local native={
        {height=26,advance={4,5,7,11,10,15,12,4,5,5,9,10,5,5,5,7,10,10,10,10,10,10,10,10,10,10,5,5,10,10,10,8,15,11,11,11,12,9,9,12,13,6,5,11,9,16,13,13,10,13,11,9,10,13,11,16,11,10,10,5,7,5,10,7,5,10,10,8,10,10,6,10,11,5,5,10,5,16,11,10,10,10,7,8,7,11,9,14,9,9,8,6,9,6,10},width={2,4,6,11,9,14,13,3,5,5,9,9,4,6,4,7,9,6,9,9,10,9,9,10,9,9,4,4,9,9,9,8,14,12,10,10,11,8,8,11,11,6,6,10,8,14,12,13,9,13,10,9,10,11,11,17,11,11,10,5,7,5,9,8,5,9,9,8,9,9,8,9,9,3,6,9,3,15,9,10,9,9,7,8,7,9,10,14,10,10,8,7,3,6,9}},
        {height=33,advance={5,6,9,14,12,19,16,5,7,7,12,12,6,7,6,8,12,12,12,12,12,12,12,12,12,12,6,6,12,12,12,10,19,14,14,14,16,12,11,16,16,8,6,14,12,20,17,17,13,17,14,12,12,16,13,20,14,13,12,7,8,7,12,9,7,13,13,11,13,12,8,13,14,6,6,13,6,21,14,13,13,13,9,10,9,14,12,18,12,12,10,8,12,8,12},width={2,4,8,14,11,18,16,4,6,6,11,11,5,6,4,9,12,8,12,11,13,11,12,12,12,12,4,5,11,11,11,10,18,15,12,12,14,10,10,14,13,7,7,13,10,17,14,15,11,15,13,11,13,13,15,21,14,14,12,6,9,6,12,10,6,11,12,10,12,12,9,12,11,4,7,12,4,18,11,12,12,12,8,10,9,11,13,18,12,13,10,8,3,8,11}},
        {height=40,advance={7,7,12,17,15,23,19,6,8,8,14,15,7,8,7,10,15,15,15,15,15,15,15,15,15,15,7,7,15,15,15,12,23,17,17,16,19,14,14,19,20,9,8,17,14,24,21,21,16,21,17,14,15,19,16,25,17,16,15,8,10,8,15,11,8,15,16,13,16,15,10,16,17,7,7,15,7,25,17,16,16,16,11,13,10,17,14,22,14,14,12,10,14,10,15},width={2,5,9,17,14,22,19,4,8,8,14,14,6,8,5,11,14,9,14,14,15,13,14,14,14,14,5,6,14,13,14,12,22,19,15,15,17,12,12,17,16,9,9,16,12,21,17,19,14,19,15,13,15,16,18,26,17,17,15,7,11,7,14,12,8,13,14,12,14,14,12,14,14,5,8,14,4,22,14,15,14,14,10,12,11,14,16,22,15,16,12,10,4,10,14}},
    }
    local function measure(font,text)
        local data=native[font]; local result=0
        for i=1,#text do local index=text:byte(i)-31; result=result+(i==#text and data.width[index] or data.advance[index]) end
        return result
    end
    getTextManager=function() return {MeasureStringX=function(_,font,text) return measure(font,text) end,getFontHeight=function(_,font) return native[font].height end} end
    ISPanelJoypad.prerender=function() end
    assert(measure(UIFont.Small,"Background jobs 5 | Completed 130 | Failed 2")==368)
    assert(measure(UIFont.Medium,"Background jobs 5 | Completed 130 | Failed 2")==467)
    assert(measure(UIFont.Large,"Background jobs 5 | Completed 130 | Failed 2")==573)
    local managed={}; Element.addToUIManager=function(self) managed[self]=true end; Element.removeFromUIManager=function(self) managed[self]=nil end
    Events={OnKeyPressed={Add=function() end,Remove=function() end}}
    local screenWidth,screenHeight=1920,1080
    getPlayerScreenWidth=function() return screenWidth end; getPlayerScreenHeight=function() return screenHeight end
    getPlayerScreenLeft=function() return 31 end; getPlayerScreenTop=function() return 47 end
    local prefs=Settings.defaults()
    local paused="Guidance paused. Resume after reviewing the route."
    local view={revision=1,plan={stops={{id="home"}}},execution={status="paused",reached={}},guidance={warning=paused},settings={values=prefs},capabilities={guidanceSound=true}}
    local _,app=workspace(view)
    local opened=0; UI.open=function(target) assert(target==app); opened=opened+1; return true end
    local detach=UI.install(app); local panel
    for candidate in pairs(managed) do panel=candidate end
    local events={}; local clip
    local function recorder(target)
        target.setStencilRect=function(_,x,y,w,h) clip={x=x,y=y,width=w,height=h} end
        target.clearStencilRect=function() clip=nil end
        target.drawText=function(self,text,x,y,r,g,b,a,font)
            events[#events+1]={text=text,x=x,y=y+self:getYScroll(),width=measure(font,text),height=native[font].height,clip=clip}
        end
    end
    recorder(panel)
    local function frame()
        events={}; local body=panel.atlasGuidanceBody
        if body then recorder(body) end
        panel:prerender(); return body
    end
    local body=frame()
    assert(panel.visible and panel.width==440 and panel.x==771 and panel.y==59,"compact guidance must retain the player's viewport anchoring")
    assert((body or panel):getScrollHeight()==(body or panel).height and (body or panel):getYScroll()==0,"the reviewed paused guidance must fit without overflow")
    local last
    for _,event in ipairs(events) do
        assert(event.clip and event.x>=event.clip.x and event.x+event.width<=event.clip.x+event.clip.width,"native glyphs must fit within the text viewport")
        assert(event.y>=event.clip.y and event.y+event.height<=event.clip.y+event.clip.height,"every paused guidance line must remain fully visible")
        assert(not last or last.y+last.height<=event.y,"native text lines must not overlap")
        last=event
    end
    assert(last.text=="Driving time unavailable" and body.y+last.y+last.height<panel.children[1].y,"the final estimate must remain above the action row")
    for index,control in ipairs({panel.children[1],panel.children[2],panel.children[3],panel.children[4]}) do
        assert(control.y>=body.y+body.height and control.y+control.height<=panel.height-8,"guidance actions must remain outside the text viewport")
        assert(measure(UIFont.Small,control.title)<=control.width-12,"native action text must remain readable")
        app.action=nil; control:forceClick()
        assert(app.action and app.action.type==({"recenter","pauseTrip","setSetting","setMode"})[index],"resizing guidance must preserve every existing action")
    end
    assert(opened==1 and app.action.mode=="Navigate")
    for _,dimensions in ipairs({{1280,720},{1920,1080},{3440,1440}}) do
        screenWidth,screenHeight=dimensions[1],dimensions[2]
        for _,fontSize in ipairs({"normal","large","extra_large"}) do
            prefs["navigation.maneuverSize"]=fontSize; UI.update(app); body=frame()
            assert(panel.height<=screenHeight-24 and body:getScrollHeight()==body.height,"ordinary native guidance must fit every supported maneuver font without scrolling")
            for _,event in ipairs(events) do assert(event.y>=1 and event.y+event.height<=body.height-1,"scaled native guidance text must fit completely above its actions") end
        end
    end
    prefs["navigation.maneuverSize"]="large"
    local full=renderableWorkspace(view); full.width=1280; full.height=720; full.map.width=1280; full.map.height=720; full.map.pinned=true
    view.mode="Navigate"; full:layout(); full:sync()
    local fullBody=full.guidance.atlasGuidanceBody
    assert(full.guidance.visible and full.guidance.y>=full.header.y+full.header.height+8,"full-map guidance must fit below its native header at 720 pixels")
    assert(fullBody:getScrollHeight()==fullBody.height,"the full-map paused text must fit without overflow")
    full.map.symbolsUI={currentTool={}}; full:layout(); full:sync(); assert(full.guidance.visible==false,"native drawing tools must hide the complete guidance HUD")
    full.map.symbolsUI=nil; full:layout(); full:sync(); assert(full.guidance.visible and full.guidance.atlasGuidanceBody==fullBody,"returning from native drawing must restore the same HUD content")
    assert(full.map.width==1280 and full.map.height==720 and full.map.pinned,"text reflow must preserve native map geometry and pin state")
    screenWidth,screenHeight=1280,720
    local long=string.rep("Veuillez continuer vers la destination apres verification de la route. ",18)
    getTextOrNull=function(key) if key=="UI_KnoxAtlas_Final_approach_bearing__No_drivable_road_is_confirmed_" then return long end end
    view.guidance={finalGuidance={distanceTiles=20}}; view.execution.status="active"; prefs["navigation.follow"]="browse"; prefs["navigation.maneuverSize"]="extra_large"
    UI.update(app); body=frame()
    assert(panel.height<=696 and body:getScrollHeight()>body.height,"long localized guidance must fit the 720-pixel viewport through native overflow")
    local controlY=panel.children[1].y; local mapZoom=10; local mapX=20
    local function wheel(target,delta)
        if not target:onMouseWheel(delta) then mapZoom=mapZoom-delta; mapX=mapX+delta end
    end
    wheel(body,10000); frame()
    assert(mapZoom==10 and mapX==20 and body:getYScroll()==body.height-body:getScrollHeight(),"overflow wheels must be consumed without changing the map")
    last=events[#events]
    assert(last.text=="Driving time unavailable" and last.y>=1 and last.y+last.height<=body.height-1,"scrolling to the end must reveal the complete final text line")
    assert(panel.children[1].y==controlY and panel.children[1].y+panel.children[1].height<=panel.height-8,"scrolling text must never move or hide footer actions")
    panel.children[2]:forceClick(); assert(app.action.type=="pauseTrip")
    local oldPrior,oldNext=Keyboard.KEY_PRIOR,Keyboard.KEY_NEXT; Keyboard.KEY_PRIOR=201; Keyboard.KEY_NEXT=209
    body.isMouseOver=function() return false end
    local scroll=body:getYScroll(); assert(body:onKeyRelease(Keyboard.KEY_PRIOR)==false and body:getYScroll()==scroll,"keys outside HUD text must remain available to the map")
    body.isMouseOver=function() return true end
    local oldCore=getCore; getCore=function() return {isDoingTextEntry=function() return true end} end
    assert(body:onKeyRelease(Keyboard.KEY_PRIOR)==false and body:getYScroll()==scroll,"HUD hover must not consume keys during native text entry")
    getCore=oldCore
    assert(body:onKeyRelease(Keyboard.KEY_PRIOR) and body:getYScroll()>scroll,"Page Up must reach preceding overflow text while hovering the HUD")
    assert(body:onKeyRelease(Keyboard.KEY_NEXT) and body:getYScroll()==scroll,"Page Down must reach the final overflow text while hovering the HUD")
    Keyboard.KEY_PRIOR,Keyboard.KEY_NEXT=oldPrior,oldNext
    local joystick=0
    body.doRightJoystickScrolling=function(target,dx,dy)
        joystick=joystick+1; assert(target.joyfocus==panel.joyfocus and dx==0 and dy==26)
        if KnoxAtlasNativeJoystickScroll then
            local oldY,oldX,oldManager=getJoypadAimingAxisY,getJoypadAimingAxisX,UIManager
            getJoypadAimingAxisY=function() return -1 end; getJoypadAimingAxisX=function() return 0 end
            UIManager={getMillisSinceLastRender=function() return 33.3 end}
            KnoxAtlasNativeJoystickScroll(target,dx,dy)
            getJoypadAimingAxisY,getJoypadAimingAxisX,UIManager=oldY,oldX,oldManager
        else target:onMouseWheel(-1) end
    end
    panel.joyfocus={id=0,focus={}}; frame(); assert(joystick==0,"another native panel's controller focus must not scroll guidance")
    panel.joyfocus.focus=panel; scroll=body:getYScroll(); frame()
    assert(joystick==1 and body:getYScroll()>scroll and body.joyfocus==nil,"focused HUD text must use native right-stick scrolling without retaining child focus")
    panel.joyfocus=nil
    local scrollAfter=body:getYScroll(); UI.update(app); assert(body:getYScroll()==scrollAfter,"a no-op refresh must preserve reading position")
    view.guidance={maneuver={kind="arrive",instruction="You have arrived at the destination.",distanceTiles=0}}; prefs["navigation.follow"]="follow"; prefs["navigation.maneuverSize"]="normal"
    UI.update(app); body=frame()
    assert(body:getYScroll()==0 and body:getScrollHeight()==body.height,"a new arrival maneuver must show its beginning without stale overflow")
    assert(events[1].text=="You have arrived at the destination." and events[#events].text=="Driving time unavailable")
    prefs["navigation.compact"]=false; UI.update(app); assert(panel.visible==false)
    detach(); local remaining=0; for _ in pairs(managed) do remaining=remaining+1 end; assert(remaining==0)
    getTextManager,getTextOrNull,ISPanelJoypad.prerender,UI.open=originalManager,originalText,originalPre,originalOpen
end)

test("registered guidance roots route and consume only hovered overflow keys and restore native input",function()
    local oldPrior,oldNext=Keyboard.KEY_PRIOR,Keyboard.KEY_NEXT; Keyboard.KEY_PRIOR=201; Keyboard.KEY_NEXT=209
    local oldCore,oldMap,oldText=getCore,ISWorldMap_instance,getTextOrNull
    local oldRelease,oldConsumed=ISPanelJoypad.onKeyRelease,ISPanelJoypad.isKeyConsumed
    local originalLayout=Workspace.layout
    local nativeCompact=0
    ISPanelJoypad.onKeyRelease=function() nativeCompact=nativeCompact+1; return "native compact" end
    ISPanelJoypad.isKeyConsumed=function(_,key) return key==777 end
    getCore=function() return {isDoingTextEntry=function() return false end,getScreenWidth=function() return fixtureScreenWidth end,getScreenHeight=function() return fixtureScreenHeight end} end
    getTextOrNull=function(key)
        if key=="UI_KnoxAtlas_Final_approach_bearing__No_drivable_road_is_confirmed_" then return string.rep("Guidance overflow ",300) end
    end
    ISWorldMap_instance=nil
    local managed={}; Element.addToUIManager=function(self) managed[self]=true end; Element.removeFromUIManager=function(self) managed[self]=nil end
    local registrations=0
    Events={OnKeyPressed={Add=function() registrations=registrations+1 end,Remove=function() registrations=registrations-1 end}}
    getPlayerScreenWidth=function() return 1280 end; getPlayerScreenHeight=function() return 720 end
    getPlayerScreenLeft=function() return 0 end; getPlayerScreenTop=function() return 0 end
    local view={mode="Navigate",plan={stops={}},execution={status="active"},guidance={finalGuidance={distanceTiles=20}},settings={values=Settings.defaults()}}
    local _,app=workspace(view)
    local detach=UI.install(app); local compact
    for panel in pairs(managed) do compact=panel end
    assert(UI.install(app)==detach and registrations==1,"repeated install must retain one root and one shortcut callback")
    local body=compact.atlasGuidanceBody
    body.isMouseOver=function() return true end
    local function dispatch(root,key,phase)
        if nativeKeyDispatch then return nativeKeyDispatch(root,key,phase or "release") end
        if root.visible==false or not root.wantKeyEvents then return false end
        local callback=phase=="press" and root.onKeyPress or phase=="repeat" and root.onKeyRepeat or not phase and root.onKeyRelease
        if callback then callback(root,key) end
        return root.isKeyConsumed and root:isKeyConsumed(key)==true or false
    end
    local function reaches(root,target)
        target:setYScroll(-target.height*2)
        local before=target:getYScroll()
        assert(dispatch(root,Keyboard.KEY_PRIOR,"press") and dispatch(root,Keyboard.KEY_PRIOR,"repeat") and target:getYScroll()==before,"hovered overflow must consume native press and repeat without an extra release action")
        assert(dispatch(root,Keyboard.KEY_PRIOR) and target:getYScroll()>before,"registered root must deliver and consume Page Up")
        assert(dispatch(root,Keyboard.KEY_NEXT) and math.abs(target:getYScroll()-before)<0.001,"registered root must deliver and consume Page Down")
    end
    local function passes(root,target,key,consumed)
        target:setYScroll(-200)
        assert(dispatch(root,key)==(consumed==true) and target:getYScroll()==-200,"out-of-scope keys must preserve native consumption and never scroll guidance")
    end
    reaches(compact,body)
    local beforeNative=nativeCompact
    passes(compact,body,Keyboard.KEY_UP); assert(nativeCompact==beforeNative+1,"unhandled gameplay keys must reach the inherited compact callback")
    passes(compact,body,777,true)
    body.isMouseOver=function() return false end; passes(compact,body,Keyboard.KEY_PRIOR)
    body.isMouseOver=function() return true end
    getCore=function() return {isDoingTextEntry=function() return true end,getScreenWidth=function() return fixtureScreenWidth end,getScreenHeight=function() return fixtureScreenHeight end} end; passes(compact,body,Keyboard.KEY_PRIOR)
    getCore=function() return {isDoingTextEntry=function() return false end,getScreenWidth=function() return fixtureScreenWidth end,getScreenHeight=function() return fixtureScreenHeight end} end
    compact:setVisible(false); passes(compact,body,Keyboard.KEY_PRIOR); compact:setVisible(true)
    body:setVisible(false); passes(compact,body,Keyboard.KEY_PRIOR); body:setVisible(true)
    local overflow=body:getScrollHeight(); body:setScrollHeight(body.height); passes(compact,body,Keyboard.KEY_PRIOR); body:setScrollHeight(overflow)
    compact.joyfocus={id=0,focus=compact.children[1]}; reaches(compact,body); compact.joyfocus=nil

    local full=renderableWorkspace(view); full.active=true; full:layout(); full:sync()
    local map=full.map; map.playerNum=0; map:setWantKeyEvents(true)
    local nativeMap=0
    local nativeRelease=function() nativeMap=nativeMap+1; return "native map" end
    local nativeConsumed=function(_,key) return key==777 end
    map.onKeyRelease=nativeRelease; map.isKeyConsumed=nativeConsumed
    Workspace.layout=function() end
    local detachMap=UI.attach(map,app); local work=map.children[1]
    Workspace.layout=originalLayout
    for key,value in pairs(full) do if key~="app" then work[key]=value end end
    work.app=app; work.releaseFocus=function() end; work.updateDialogs=function() end
    local fullBody=work.guidance.atlasGuidanceBody
    fullBody.isMouseOver=function() return true end
    assert(fullBody:getScrollHeight()>fullBody.height,"full-map control must have real measured overflow")
    assert(UI.attach(map,app)==detachMap,"repeated map attachment must retain its original wrappers")
    reaches(map,fullBody)
    local beforeMap=nativeMap
    passes(map,fullBody,Keyboard.KEY_UP); assert(nativeMap==beforeMap+1,"unhandled gameplay keys must reach the native map callback")
    passes(map,fullBody,777,true)
    fullBody.isMouseOver=function() return false end; passes(map,fullBody,Keyboard.KEY_PRIOR); fullBody.isMouseOver=function() return true end
    getCore=function() return {isDoingTextEntry=function() return true end,getScreenWidth=function() return fixtureScreenWidth end,getScreenHeight=function() return fixtureScreenHeight end} end; passes(map,fullBody,Keyboard.KEY_PRIOR)
    getCore=function() return {isDoingTextEntry=function() return false end,getScreenWidth=function() return fixtureScreenWidth end,getScreenHeight=function() return fixtureScreenHeight end} end
    work.search.isFocused=function() return true end; passes(map,fullBody,Keyboard.KEY_PRIOR); work.search.isFocused=function() return false end
    work.sheet={}; passes(map,fullBody,Keyboard.KEY_PRIOR); work.sheet=nil
    map.symbolsUI={currentTool={}}; passes(map,fullBody,Keyboard.KEY_PRIOR); map.symbolsUI=nil
    work.active=false; passes(map,fullBody,Keyboard.KEY_PRIOR); work.active=true
    work.guidance:setVisible(false); passes(map,fullBody,Keyboard.KEY_PRIOR); work.guidance:setVisible(true)
    map:setVisible(false); passes(map,fullBody,Keyboard.KEY_PRIOR); map:setVisible(true)
    local fullOverflow=fullBody:getScrollHeight(); fullBody:setScrollHeight(fullBody.height); passes(map,fullBody,Keyboard.KEY_PRIOR); fullBody:setScrollHeight(fullOverflow)
    work.joyfocus={id=0,focus=work.guidanceButtons[1]}; reaches(map,fullBody); work.joyfocus=nil
    ISWorldMap_instance=map; UI.update(app)
    assert(compact.visible==false,"native full-map visibility must hide the compact root")
    passes(compact,body,Keyboard.KEY_PRIOR)
    map:setVisible(false); UI.update(app); assert(compact.visible,"closing the map must restore compact guidance")
    ISWorldMap_instance=nil; map:setVisible(true)
    detachMap(); detachMap()
    assert(map.onKeyRelease==nativeRelease and map.isKeyConsumed==nativeConsumed and map.wantKeyEvents==true,"detach must restore native map callbacks and retain its existing key registration")
    assert(dispatch(map,777) and map:onKeyRelease(Keyboard.KEY_UP)=="native map","native keyboard input must remain usable after detach")
    Workspace.layout=function() end
    local detachAgain=UI.attach(map,app); local attachedWork=map.children[1]; attachedWork.releaseFocus=function() end
    Workspace.layout=originalLayout
    local atlasRelease,atlasConsumed=map.onKeyRelease,map.isKeyConsumed
    local outerRelease=function(self,key) return atlasRelease(self,key) end
    local outerConsumed=function(self,key) return atlasConsumed(self,key) end
    map.onKeyRelease=outerRelease; map.isKeyConsumed=outerConsumed
    detachAgain()
    assert(map.onKeyRelease==outerRelease and map.isKeyConsumed==outerConsumed and dispatch(map,777),"detach must preserve later wrappers and disable only Atlas behavior inside them")
    local compactRelease,compactConsumed=compact.onKeyRelease,compact.isKeyConsumed
    local outerCompactRelease=function(self,key) return compactRelease(self,key) end
    local outerCompactConsumed=function(self,key) return compactConsumed(self,key) end
    compact.onKeyRelease=outerCompactRelease; compact.isKeyConsumed=outerCompactConsumed; compact:setWantKeyEvents(false)
    detach()
    assert(compact.onKeyRelease==outerCompactRelease and compact.isKeyConsumed==outerCompactConsumed and compact.wantKeyEvents==false,"compact cleanup must retain later callbacks and property changes")
    compact:setWantKeyEvents(true)
    passes(compact,body,Keyboard.KEY_PRIOR)
    assert(dispatch(compact,777),"later compact wrappers must retain native input after Atlas detaches")
    assert(registrations==0 and managed[compact]==nil,"detach must unregister the compact root and shortcut callback")
    local detachFresh=UI.install(app); local fresh
    for panel in pairs(managed) do fresh=panel end
    assert(fresh~=compact and registrations==1,"a fresh install must create one new compact root")
    detach()
    assert(registrations==1 and managed[fresh],"an old detach must not unregister the current installation")
    detachFresh(); detachFresh()
    assert(rawget(fresh,"onKeyRelease")==nil and rawget(fresh,"isKeyConsumed")==nil and fresh.wantKeyEvents==nil,"owned compact callbacks and key registration must restore their original state")
    assert(registrations==0,"the fresh install must also unregister its shortcut callback")
    getCore,ISWorldMap_instance,getTextOrNull=oldCore,oldMap,oldText
    ISPanelJoypad.onKeyRelease,ISPanelJoypad.isKeyConsumed=oldRelease,oldConsumed
end)

test("native wheel trees keep guidance reading separate from map zoom",function()
    local oldMap,oldText=ISWorldMap_instance,getTextOrNull
    local oldInitialise=Workspace.initialise
    local oldHover=Element.isMouseOver
    local mouseX,mouseY=0,0
    Element.isMouseOver=function(self)
        local x,y=self:getAbsoluteX(),self:getAbsoluteY()
        return mouseX>=x and mouseX<x+self.width and mouseY>=y and mouseY<y+self.height
    end
    local managed={}
    Element.addToUIManager=function(self) managed[self]=true end
    Element.removeFromUIManager=function(self) managed[self]=nil end
    Events={OnKeyPressed={Add=function() end,Remove=function() end}}
    getPlayerScreenWidth=function() return 1920 end; getPlayerScreenHeight=function() return 1080 end
    getPlayerScreenLeft=function() return 0 end; getPlayerScreenTop=function() return 0 end
    ISWorldMap_instance=nil
    local view={mode="Navigate",plan={stops={}},execution={status="paused"},guidance={warning="Guidance paused. Resume after reviewing the route."},settings={values=Settings.defaults()}}
    local _,app=workspace(view)
    local detachCompact=UI.install(app); local compact
    for panel in pairs(managed) do compact=panel end
    local map=element(31,47,1920,1080)
    local zoomCalls=0
    local function resetMap()
        if nativeWheelMap then map.mapAPI=nativeWheelMap()
        else
            local zoom=18
            map.mapAPI={zoomAt=function(_,x,y,delta) zoom=zoom-math.floor(delta)*0.5 end,
                getZoomF=function() return zoom end,getCenterWorldX=function() return 1000 end,getCenterWorldY=function() return 2000 end}
        end
    end
    local nativeWheel=KnoxAtlasNativeMapWheel or function(self,delta) self.mapAPI:zoomAt(self:getMouseX(),self:getMouseY(),delta); return true end
    map.getMouseX=function(self) return mouseX-self:getAbsoluteX() end
    map.getMouseY=function(self) return mouseY-self:getAbsoluteY() end
    local originalWheel=function(self,delta) zoomCalls=zoomCalls+1; return nativeWheel(self,delta) end
    map.onMouseWheel=originalWheel
    Workspace.initialise=function(self) self:createChildren() end
    local detachMap=UI.attach(map,app); local work=map.children[1]
    Workspace.initialise=oldInitialise
    work.releaseFocus=function() end
    work:layout(); work:sync()
    local hud,body=work.guidance,work.guidance.atlasGuidanceBody
    assert(work.wantMouseEvents==false,"the workspace must retain its transparent general mouse policy")
    local function portableTree(root,delta)
        for index=#root.children,1,-1 do
            local child=root.children[index]
            if child.visible~=false and child:isMouseOver() and portableTree(child,delta) then return root.wantMouseEvents~=false end
        end
        return root.onMouseWheel and root:onMouseWheel(delta)==true or false
    end
    local function wheel(root,x,y,delta)
        mouseX,mouseY=x,y
        if nativeWheelDispatch then return nativeWheelDispatch(root,x,y,delta) end
        if root.visible==false or not root:isMouseOver() then return false end
        return portableTree(root,delta)
    end
    local function at(target,x,y) return target:getAbsoluteX()+x,target:getAbsoluteY()+y end
    local function unchanged(target,root,x,y,delta,expectedScroll)
        resetMap(); zoomCalls=0
        assert(map.mapAPI:getZoomF()==18 and map.mapAPI:getCenterWorldX()==1000 and map.mapAPI:getCenterWorldY()==2000,
            "the independent native map control must start at zoom 18 and center 1000,2000, got "..map.mapAPI:getZoomF().." "..map.mapAPI:getCenterWorldX().." "..map.mapAPI:getCenterWorldY())
        assert(wheel(root,x,y,delta),"a hovered HUD must consume its wheel at the registered root")
        assert(map.mapAPI:getZoomF()==18 and map.mapAPI:getCenterWorldX()==1000 and map.mapAPI:getCenterWorldY()==2000 and zoomCalls==0,"HUD input must leave native map target zoom and center unchanged, got "..map.mapAPI:getZoomF().." "..map.mapAPI:getCenterWorldX().." "..map.mapAPI:getCenterWorldY().." calls "..zoomCalls)
        assert(target:getYScroll()==expectedScroll,"the native tree must deliver each text wheel exactly once")
    end
    local x,y=at(body,100,50)
    assert(body:getScrollHeight()==body.height,"the retained fitting-content failure must be represented")
    unchanged(body,map,x,y,1,0)
    unchanged(body,map,x,y,0,0)
    local compactBody=compact.atlasGuidanceBody
    x,y=at(compactBody,100,50); unchanged(compactBody,compact,x,y,1,0)
    local fullFooter=work.guidanceButtons[2]
    x,y=at(fullFooter,4,4); unchanged(body,map,x,y,1,0)
    app.action=nil; fullFooter:forceClick(); assert(app.action.type=="pauseTrip","the full-map footer must retain its click action")
    getTextOrNull=function(key)
        if key=="UI_KnoxAtlas_Final_approach_bearing__No_drivable_road_is_confirmed_" then return string.rep("Guidance overflow ",300) end
    end
    view.guidance={finalGuidance={distanceTiles=20}}; work:sync()
    body=hud.atlasGuidanceBody; assert(body:getScrollHeight()>body.height,"the overflow control must contain more text than the viewport")
    body:setYScroll(0); x,y=at(body,100,50)
    unchanged(body,map,x,y,1,-36)
    unchanged(body,map,x,y,0.25,-45)
    unchanged(body,map,x,y,0,-45)
    unchanged(body,map,x,y,-0.5,-27)
    x,y=at(fullFooter,4,4); unchanged(body,map,x,y,1,-27)
    local function nativeZoom(x,y)
        resetMap(); zoomCalls=0
        assert(wheel(map,x,y,1) and zoomCalls==1 and map.mapAPI:getZoomF()==17.5,"one outside wheel must reach the stock map callback and native half-step target zoom")
    end
    nativeZoom(map.x+20,map.y+map.height-20)
    hud:setVisible(false); nativeZoom(at(body,100,50)); hud:setVisible(true)
    body:setVisible(false); x,y=at(body,100,50); unchanged(body,map,x,y,1,-27); body:setVisible(true)
    work.active=false; work:setVisible(false); nativeZoom(at(body,100,50)); work.active=true; work:setVisible(true)
    map.symbolsUI={currentTool={}}; work:sync(); assert(hud.visible==false); nativeZoom(at(body,100,50)); map.symbolsUI=nil; work:sync()
    map:setVisible(false); resetMap(); zoomCalls=0
    assert(not wheel(map,0,0,1) and zoomCalls==0,"a hidden root must not claim input")
    map:setVisible(true)
    work.opened=function() end; work.updateDialogs=function() end
    UI.update(app); compactBody=compact.atlasGuidanceBody
    compactBody:setYScroll(0); x,y=at(compactBody,100,50)
    unchanged(compactBody,compact,x,y,1,-36)
    unchanged(compactBody,compact,x,y,0.25,-45)
    x,y=at(compact.children[2],4,4); unchanged(compactBody,compact,x,y,1,-45)
    app.action=nil; compact.children[2]:forceClick(); assert(app.action.type=="pauseTrip","compact footer clicks must retain their existing action")
    assert(not wheel(compact,compact.x-1,compact.y,1),"a compact root must leave input outside its rectangle unclaimed")
    compact:setVisible(false); assert(not wheel(compact,x,y,1),"a hidden compact root must not claim input"); compact:setVisible(true)
    assert(UI.attach(map,app)==detachMap and UI.install(app)==detachCompact,"repeated installation must retain the same wheel routing")
    detachMap(); detachMap(); map.mapAPI=nil
    assert(map.onMouseWheel==originalWheel and map.children[1]==nil,"map detach must restore the native callback and remove its workspace")
    nativeZoom(map.x+20,map.y+map.height-20)
    map.mapAPI=nil
    Workspace.initialise=function(self) self:createChildren() end
    local detachAgain=UI.attach(map,app); Workspace.initialise=oldInitialise
    local fresh=map.children[1]; fresh.releaseFocus=function() end; fresh:sync()
    body=fresh.guidance.atlasGuidanceBody; body:setYScroll(0); x,y=at(body,100,50)
    unchanged(body,map,x,y,1,-36)
    local atlasWheel=map.onMouseWheel
    local outerWheel=function(self,delta) return atlasWheel(self,delta) end
    map.onMouseWheel=outerWheel
    detachAgain(); assert(map.onMouseWheel==outerWheel,"detach must preserve a later wheel wrapper")
    nativeZoom(x,y)
    detachCompact(); detachCompact()
    ISWorldMap_instance,getTextOrNull=oldMap,oldText
    Element.isMouseOver=oldHover
end)

test("native guidance cues are optional, deduplicated, and stop when guidance pauses",function()
    local sounds={}
    getSoundManager=function() return {playUISound=function(_,sound) sounds[#sounds+1]=sound;return #sounds end} end
    local view={plan={stops={}},execution={id="trip",status="active",calculationSignature="route"},guidance={maneuver={kind="left",distanceFromStart=100,distanceTiles=100,edgeId="left"}},settings={values=Settings.defaults()},capabilities={guidanceSound=true}}
    local app={playerNum=0,view=function() return view end,dispatch=function() return true end}
    now=50000; local detach=UI.install(app)
    view.guidance.maneuver.distanceTiles=70; UI.update(app); assert(#sounds==0,"sound is off by default")
    view.settings.values["navigation.sound"]=true; UI.update(app); assert(#sounds==1 and sounds[1]=="UISelectListItem")
    now=60000; UI.update(app); assert(#sounds==1,"a maneuver cannot cue again on every frame")
    view.guidance.maneuver={kind="arrive",distanceFromStart=200,distanceTiles=50,stopId="depot"}; view.execution.status="paused"
    UI.update(app); assert(#sounds==1,"paused guidance cannot play a cue")
    view.execution.status="active"; view.clock={paused=true}; UI.update(app); assert(#sounds==1,"a paused game cannot emit a pending cue")
    view.clock.paused=false; UI.update(app); assert(#sounds==2)
    view.guidance.maneuver={kind="right",distanceFromStart=210,distanceTiles=20,edgeId="right"}
    now=61000; UI.update(app); assert(#sounds==2,"adjacent maneuvers cannot generate rapid repeated cues")
    now=62000; UI.update(app); assert(#sounds==3)
    view.settings.values["navigation.sound"]=false
    view.guidance.maneuver={kind="u_turn",distanceFromStart=220,distanceTiles=10,edgeId="return"}; now=65000; UI.update(app); assert(#sounds==3)
    detach(); getSoundManager=nil
end)

test("zero native sound handles remain pending with bounded retries and errors stop further attempts",function()
    local attempts,handle=0,0
    getSoundManager=function() return {playUISound=function()
        attempts=attempts+1
        if handle=="error" then error("native sound unavailable") end
        return handle
    end} end
    local view={plan={stops={}},execution={id="muted-trip",status="active"},guidance={maneuver={kind="left",distanceTiles=30,edgeId="left"}},settings={values=Settings.defaults()},capabilities={guidanceSound=true}}
    view.settings.values["navigation.sound"]=true
    local app={playerNum=0,view=function() return view end,dispatch=function() return true end}
    now=70000;local detach=UI.install(app)
    assert(attempts==1,"A native zero return is an attempt, not a sound instance")
    now=71999;UI.update(app);assert(attempts==1,"Muted cues cannot retry on every frame")
    handle=42;now=72000;UI.update(app);assert(attempts==2,"An unmuted maneuver can retry after the throttle")
    now=75000;UI.update(app);assert(attempts==2,"A successful sound instance consumes the maneuver cue")
    view.guidance.maneuver={kind="arrive",distanceTiles=10,stopId="depot"};handle="error"
    UI.update(app);assert(attempts==3)
    now=80000;UI.update(app);assert(attempts==3,"A native exception cannot repeat every update")
    detach();getSoundManager=nil
end)

local function nativeLayoutFont(size)
    local fonts={
        [1]={
            {height=16,advance={3,3,5,7,6,9,8,3,3,3,6,6,3,3,3,4,6,6,6,6,6,6,6,6,6,6,3,3,6,6,6,5,9,7,7,7,8,6,6,8,8,4,3,7,6,10,8,8,7,8,7,6,6,8,7,10,7,6,6,3,4,3,6,4,3,6,7,5,7,6,4,7,7,3,3,6,3,10,7,6,7,7,5,5,4,7,6,9,6,6,5,4,6,4,6},width={3,3,5,9,7,10,9,3,4,4,6,7,3,4,3,5,7,5,7,7,8,6,7,7,7,7,3,3,7,7,7,6,10,9,7,7,8,6,6,8,8,4,5,8,6,10,8,9,7,9,7,6,8,8,9,12,7,8,7,4,6,4,6,6,4,6,7,6,7,7,6,7,7,3,4,7,3,11,7,7,7,7,5,6,6,7,8,11,6,8,6,6,2,5,7}},
            {height=23,advance={4,4,7,10,8,13,11,4,5,5,8,8,4,5,4,6,8,8,8,8,8,8,8,8,8,8,4,4,8,8,8,7,13,10,10,9,11,8,8,11,11,5,4,10,8,14,12,12,9,12,10,8,8,11,9,14,9,9,8,5,6,5,8,6,5,9,9,7,9,9,5,9,9,4,4,9,4,14,9,9,9,9,6,7,6,9,8,12,8,8,7,6,8,6,8},width={2,3,6,10,8,13,11,3,5,5,8,8,4,5,3,6,9,5,8,9,9,8,8,9,9,9,3,4,8,8,8,7,13,11,9,9,10,7,7,10,10,6,5,9,7,12,10,11,8,11,9,8,9,10,11,15,10,10,9,5,6,4,9,8,4,8,8,7,8,8,7,8,8,3,5,8,3,13,8,9,8,8,6,7,6,8,9,13,9,9,7,6,2,6,8}},
            {height=26,advance={4,5,7,11,10,15,12,4,5,5,9,10,5,5,5,7,10,10,10,10,10,10,10,10,10,10,5,5,10,10,10,8,15,11,11,11,12,9,9,12,13,6,5,11,9,16,13,13,10,13,11,9,10,13,11,16,11,10,10,5,7,5,10,7,5,10,10,8,10,10,6,10,11,5,5,10,5,16,11,10,10,10,7,8,7,11,9,14,9,9,8,6,9,6,10},width={2,4,6,11,9,14,13,3,5,5,9,9,4,6,4,7,9,6,9,9,10,9,9,10,9,9,4,4,9,9,9,8,14,12,10,10,11,8,8,11,11,6,6,10,8,14,12,13,9,13,10,9,10,11,11,17,11,11,10,5,7,5,9,8,5,9,9,8,9,9,8,9,9,3,6,9,3,15,9,10,9,9,7,8,7,9,10,14,10,10,8,7,3,6,9}},
        },
        [3]={
            {height=26,advance={4,5,7,11,10,15,12,4,5,5,9,10,5,5,5,7,10,10,10,10,10,10,10,10,10,10,5,5,10,10,10,8,15,11,11,11,12,9,9,12,13,6,5,11,9,16,13,13,10,13,11,9,10,13,11,16,11,10,10,5,7,5,10,7,5,10,10,8,10,10,6,10,11,5,5,10,5,16,11,10,10,10,7,8,7,11,9,14,9,9,8,6,9,6,10},width={2,4,6,11,9,14,13,3,5,5,9,9,4,6,4,7,9,6,9,9,10,9,9,10,9,9,4,4,9,9,9,8,14,12,10,10,11,8,8,11,11,6,6,10,8,14,12,13,9,13,10,9,10,11,11,17,11,11,10,5,7,5,9,8,5,9,9,8,9,9,8,9,9,3,6,9,3,15,9,10,9,9,7,8,7,9,10,14,10,10,8,7,3,6,9}},
            {height=33,advance={5,6,9,14,12,19,16,5,7,7,12,12,6,7,6,8,12,12,12,12,12,12,12,12,12,12,6,6,12,12,12,10,19,14,14,14,16,12,11,16,16,8,6,14,12,20,17,17,13,17,14,12,12,16,13,20,14,13,12,7,8,7,12,9,7,13,13,11,13,12,8,13,14,6,6,13,6,21,14,13,13,13,9,10,9,14,12,18,12,12,10,8,12,8,12},width={2,4,8,14,11,18,16,4,6,6,11,11,5,6,4,9,12,8,12,11,13,11,12,12,12,12,4,5,11,11,11,10,18,15,12,12,14,10,10,14,13,7,7,13,10,17,14,15,11,15,13,11,13,13,15,21,14,14,12,6,9,6,12,10,6,11,12,10,12,12,9,12,11,4,7,12,4,18,11,12,12,12,8,10,9,11,13,18,12,13,10,8,3,8,11}},
            {height=40,advance={7,7,12,17,15,23,19,6,8,8,14,15,7,8,7,10,15,15,15,15,15,15,15,15,15,15,7,7,15,15,15,12,23,17,17,16,19,14,14,19,20,9,8,17,14,24,21,21,16,21,17,14,15,19,16,25,17,16,15,8,10,8,15,11,8,15,16,13,16,15,10,16,17,7,7,15,7,25,17,16,16,16,11,13,10,17,14,22,14,14,12,10,14,10,15},width={2,5,9,17,14,22,19,4,8,8,14,14,6,8,5,11,14,9,14,14,15,13,14,14,14,14,5,6,14,13,14,12,22,19,15,15,17,12,12,17,16,9,9,16,12,21,17,19,14,19,15,13,15,16,18,26,17,17,15,7,11,7,14,12,8,13,14,12,14,14,12,14,14,5,8,14,4,22,14,15,14,14,10,12,11,14,16,22,15,16,12,10,4,10,14}},
        },
        [5]={
            {height=38,advance={6,7,11,16,14,22,18,6,8,8,13,14,7,8,7,10,14,14,14,14,14,14,14,14,14,14,7,7,14,14,14,11,22,17,16,16,18,14,13,18,19,9,7,16,14,23,20,20,15,20,16,14,14,18,16,24,16,15,14,8,10,8,14,10,8,14,15,12,15,14,9,15,16,7,7,14,7,24,16,15,15,15,11,12,10,16,13,21,14,13,12,9,14,9,14},width={2,5,9,16,13,21,18,4,7,7,13,13,5,7,5,10,13,9,13,13,14,13,13,13,13,13,5,5,13,13,13,12,21,18,14,15,16,11,11,16,15,9,9,15,12,20,16,18,13,18,14,12,14,15,17,24,16,16,14,7,10,7,14,12,7,13,14,11,13,13,11,13,13,4,8,14,4,21,13,14,14,13,10,11,10,13,15,21,14,15,11,9,3,9,13}},
            {height=45,advance={7,8,13,19,17,26,22,7,9,9,16,17,8,9,8,12,17,17,17,17,17,17,17,17,17,17,8,8,17,17,17,13,26,20,19,19,22,16,16,21,22,11,9,19,16,27,23,23,18,23,19,16,17,22,18,28,19,18,17,10,12,10,17,12,10,17,18,15,18,17,11,18,19,8,8,17,8,28,19,18,18,18,13,14,12,19,16,24,16,16,14,11,16,11,17},width={2,5,10,18,15,25,21,5,8,8,15,15,6,9,5,12,15,10,15,15,17,15,15,16,15,15,5,6,15,15,15,13,25,21,16,17,18,13,13,18,18,10,10,17,13,23,19,21,15,21,17,15,17,18,20,29,19,18,16,8,12,8,16,14,8,15,16,13,16,15,13,16,15,5,9,16,5,25,15,16,16,16,11,13,12,15,17,25,17,17,13,11,4,11,15}},
            {height=50,advance={8,9,14,21,19,29,24,8,10,10,18,19,9,10,9,13,19,19,19,19,19,19,19,19,19,19,9,9,19,19,19,15,29,22,22,21,24,18,17,24,25,12,10,21,18,30,26,26,20,26,21,18,19,24,21,31,21,20,19,11,13,11,19,14,11,19,20,16,20,19,12,20,21,9,9,19,9,31,21,20,20,20,14,16,13,21,18,27,18,18,16,13,18,13,19},width={2,6,11,21,17,27,24,5,9,9,16,17,7,10,6,13,17,12,17,17,19,16,17,18,17,17,6,7,17,17,17,15,27,23,18,19,20,15,15,21,20,11,11,19,15,26,21,23,17,23,19,16,19,20,22,32,21,20,18,9,13,9,18,15,9,16,17,15,18,17,14,18,17,6,10,17,5,27,17,18,17,18,12,14,13,17,19,28,19,19,15,12,4,12,17}},
        },
    }
    local native=fonts[size]
    return {MeasureStringX=function(_,font,text)
        local data=native[font]; local width=0
        for index=1,#text do width=width+(index==#text and data.width[text:byte(index)-31] or data.advance[text:byte(index)-31]) end
        return width
    end,getFontHeight=function(_,font) return native[font].height end}
end


test("native font1 font3 and font5 keep full guidance and title hit areas clear of stock Symbols",function()
    local originalManager=getTextManager
    local originalWorld=ISWorldMap_instance
    local function rectangle(control)
        return {x=control:getAbsoluteX(),y=control:getAbsoluteY(),width=control.width,height=control.height}
    end
    local function intersects(a,b)
        return a.x<b.x+b.width and b.x<a.x+a.width and a.y<b.y+b.height and b.y<a.y+a.height
    end
    local nativeWidths={[1]=288,[3]=368,[5]=464}
    local nativeHeights={[1]=516,[3]=666,[5]=846}
    local observed={hud={x=430,y=297,width=420,height=283},symbols={x=806,y=0,width=464,height=846},lowerCell={x=828,y=337,width=44,height=44}}
    assert(intersects(observed.hud,observed.symbols) and intersects(observed.hud,observed.lowerCell),"the captured font5 baseline covers a lower native symbol cell")
    for _,fontSize in ipairs({1,3,5}) do
        local manager=nativeLayoutFont(fontSize);getTextManager=function() return manager end
        for _,offset in ipairs({{0,0,0,0},{31,47,101,29}}) do
            for _,shown in ipairs({false,true}) do
                local prefs=Settings.defaults();prefs["navigation.maneuverSize"]="extra_large";prefs["performance.diagnostics"]=true
                local scope={kind="entity"}
                local view={revision=1,mode="Navigate",settings={values=prefs},results={rows={}},effectiveQueryScope=scope,
                    plan={stops={{id="home"}}},execution={status="paused",reached={}},guidance={warning="Guidance paused. Resume after reviewing the route."},
                    capabilities={guidanceSound=true},diagnostics={jobs={queued={{},{},{},{},{},{},{}},completed=8,failed=0}}}
                local _,app=workspace(view)
                local map=element(offset[1],offset[2],1280,720);map.pinned=true;map.parent=element(offset[3],offset[4])
                local symbols=element(806,0,nativeWidths[fontSize],nativeHeights[fontSize]);symbols.parent=map;symbols.isVisible=function() return shown end;map.symbolsUI=symbols
                local originalLayout=Workspace.layout;Workspace.layout=function() end
                local detach=UI.attach(map,app);Workspace.layout=originalLayout
                local work=map.children[1];work:createChildren();work.releaseFocus=function() end
                work.search:setText("FreshAlpha");work.lastObservedText="FreshAlpha";work.search:focus();work.keyboardControl=work.search
                local callbacks={};for index,control in ipairs(work.headerButtons) do callbacks[index]=control.onclick end
                local body
                for _,size in ipairs({{1280,720},{1920,1080},{3440,1440},{1280,720}}) do
                    fixtureScreenWidth,fixtureScreenHeight=size[1],size[2]
                    map:setWidth(size[1]);map:setHeight(size[2]);symbols:setX(size[1]-10-symbols.width);symbols:setY(symbols.height>size[2] and 0 or 10)
                    work:prerender();body=work.guidance.atlasGuidanceBody
                    local hud=rectangle(work.guidance);local palette=rectangle(symbols)
                    assert(work.guidance.visible and hud.width==420 and hud.x>=work:getAbsoluteX()+12 and hud.x+hud.width<=work:getAbsoluteX()+work.width-12,"full guidance must retain its width and fit inside the native map")
                    if shown then assert(hud.x+hud.width<=palette.x-12 and not intersects(hud,palette),"the complete guidance panel and footer must clear every native Symbols hit area")
                    else assert(work.guidance.x==(work.width-420)/2,"closing Symbols must retain the centered full HUD") end
                    local expectedCentered=(work.width-420)/2
                    if not shown or expectedCentered+420<=symbols.x-12 then assert(work.guidance.x==expectedCentered,"layouts with sufficient space must keep their existing centered HUD") end
                    local title={x=work.header:getAbsoluteX()+12,y=work.header:getAbsoluteY()+4,width=manager:MeasureStringX(UIFont.Small,"KnoxAtlas"),height=manager:getFontHeight(UIFont.Small)}
                    for index,control in ipairs(work.headerButtons) do
                        assert(not intersects(title,rectangle(control)),"the measured KnoxAtlas title must keep a separate hit area from every mode button")
                        assert(control.onclick==callbacks[index] and control.tooltip==control.atlasTitle,"layout must retain the existing tab callback and full tooltip")
                        assert(manager:MeasureStringX(UIFont.Small,control.title)<=control.width-12,"intentional mode truncation must remain inside its existing control")
                    end
                    if fontSize~=5 then assert(work.headerButtons[1].x==110,"font1 and font3 must retain the existing first mode offset") end
                    assert(work.guidance.y>=work.header.y+work.header.height+8 and work.guidance.y+work.guidance.height<=work.height-140,"full guidance must retain its header clearance and bottom anchoring")
                    for _,control in ipairs(work.guidanceButtons) do
                        assert(control.y>=body.y+body.height and control.y+control.height<=work.guidance.height-8,"footer actions must remain outside the scroll text viewport")
                        assert(control.x>=10 and control.x+control.width<=work.guidance.width-10 and manager:MeasureStringX(UIFont.Small,control.title)<=control.width-12,"each guidance action must fit with its full native font label")
                    end
                    for _,row in ipairs(work.guidance.atlasGuidanceRows) do assert(manager:MeasureStringX(row.font,row.text)<=work.guidance.width-104,"all guidance text must wrap inside its measured text width") end
                    body:setYScroll(math.max(body.height-body:getScrollHeight(),-20))
                    local scroll=body:getYScroll();local priorBody=body
                    work:prerender();work:layout();work:sync()
                    assert(work.guidance.atlasGuidanceBody==priorBody and body:getYScroll()==scroll,"no-op refresh must retain the same text body and reading position")
                    assert(work.search:getText()=="FreshAlpha" and work.search.focused and work.keyboardControl==work.search and view.effectiveQueryScope==scope and map.pinned,"layout and resize must preserve query, focus, scope and native pin")
                    assert(map.x==offset[1] and map.y==offset[2] and map.parent.x==offset[3] and map.parent.y==offset[4] and symbols.width==nativeWidths[fontSize] and symbols.height==nativeHeights[fontSize] and symbols.x==size[1]-10-symbols.width,"Atlas layout must never mutate native map or Symbols geometry")
                    if fontSize==5 and shown and offset[1]==0 and offset[3]==0 and size[1]==1280 then
                        assert(work.guidance.x==374 and work.guidance.width==420 and work.guidance.y==297 and work.guidance.height==283 and body.height==165 and body:getScrollHeight()==398,"the captured font5 geometry must preserve its complete measured text and footer while moving left of Symbols")
                        assert(not intersects(hud,observed.lowerCell),"the previously covered lower native symbol cell must be entirely free")
                    end
                    symbols.currentTool={};work:layout();work:sync();assert(not work.guidance.visible and not work.header.visible,"native tool activation must hide Atlas controls")
                    symbols.currentTool=nil;work:layout();work:sync();assert(work.guidance.visible and work.header.visible and work.guidance.atlasGuidanceBody==body and body:getYScroll()==scroll,"returning from a native tool must restore the retained HUD and reading position")
                end
                local priorX=work.guidance.x
                symbols:setX(symbols.x-50);work:prerender()
                if shown and fontSize==5 then assert(work.guidance.x==priorX-50,"moving the actual native palette without resizing the map must refit the HUD") end
                work.headerButtons[1]:forceClick();assert(app.action.type=="setMode" and app.action.mode=="Explore","the measured title gap must preserve the existing mode action")
                detach()
            end
        end
    end
    fixtureScreenWidth,fixtureScreenHeight=1280,720
    getTextManager,ISWorldMap_instance=originalManager,originalWorld
end)

test("compact guidance retains native viewport anchoring and footer geometry at font1 font3 and font5",function()
    local originalManager,originalWorld=getTextManager,ISWorldMap_instance
    local originalWidth,originalHeight,originalLeft,originalTop=getPlayerScreenWidth,getPlayerScreenHeight,getPlayerScreenLeft,getPlayerScreenTop
    ISWorldMap_instance=nil
    local managed={};Element.addToUIManager=function(self) managed[self]=true end;Element.removeFromUIManager=function(self) managed[self]=nil end
    Events={OnKeyPressed={Add=function() end,Remove=function() end}}
    local width,height=1280,720
    getPlayerScreenWidth=function() return width end;getPlayerScreenHeight=function() return height end
    getPlayerScreenLeft=function() return 31 end;getPlayerScreenTop=function() return 47 end
    for _,fontSize in ipairs({1,3,5}) do
        local manager=nativeLayoutFont(fontSize);getTextManager=function() return manager end
        local prefs=Settings.defaults();prefs["navigation.maneuverSize"]="extra_large"
        local view={revision=1,settings={values=prefs},plan={stops={{id="home"}}},execution={status="paused",reached={}},guidance={warning="Guidance paused. Resume after reviewing the route."},capabilities={guidanceSound=true}}
        local _,app=workspace(view);local detach=UI.install(app);local panel;for value in pairs(managed) do panel=value end
        for _,size in ipairs({{1280,720},{1920,1080},{3440,1440},{1280,720}}) do
            width,height=size[1],size[2];UI.update(app)
            local body=panel.atlasGuidanceBody
            assert(panel.visible and panel.width==440 and panel.x==31+(width-440)/2 and panel.y==59 and panel.height<=height-24,"compact guidance must retain native viewport and parent offsets at every font")
            for _,control in ipairs(panel.children) do
                if control~=body then assert(control.x>=10 and control.x+control.width<=panel.width-10 and control.y>=body.y+body.height and control.y+control.height<=panel.height-8,"compact guidance must keep every footer hit area separate from the complete text body") end
            end
            local scroll=math.max(body.height-body:getScrollHeight(),-20);body:setYScroll(scroll);UI.update(app)
            assert(panel.atlasGuidanceBody==body and body:getYScroll()==scroll,"compact no-op refresh must retain the same text and scroll state")
        end
        for _,status in ipairs({"finished","complete"}) do
            view.execution.status=status; view.guidance={status=status,warning="Trip finished."}; UI.update(app)
            assert(panel.visible==false,"a terminal execution must not reopen compact guidance")
        end
        view.execution.status="paused"; UI.update(app)
        assert(panel.visible,"a paused execution must still expose compact guidance")
        detach();local remaining=0;for _ in pairs(managed) do remaining=remaining+1 end
        assert(remaining==0,"the compact guidance check must release its root panel")
    end
    getTextManager,ISWorldMap_instance=originalManager,originalWorld
    getPlayerScreenWidth,getPlayerScreenHeight,getPlayerScreenLeft,getPlayerScreenTop=originalWidth,originalHeight,originalLeft,originalTop
end)

test("visible native symbols reserve space before a drawing tool is selected",function()
    local view={mode="Explore",settings={values=Settings.defaults()},inspector={entity={id="item:Base.Nails",name="Nails",kind="item"}}}
    local work=renderableWorkspace(view); local visible=true
    work.map.symbolsUI=element(1090,10,180,516);work.map.symbolsUI.isVisible=function() return visible end
    work:sync()
    assert(work.right.x+work.right.width<=1280-180-20,"the inspector must end before the visible native palette")
    assert(work.header.visible and work.left.visible and work.right.visible,"a visible palette alone must preserve Atlas browsing controls")
    visible=false; work:layout(); work:sync()
    assert(work.right.x+work.right.width==1268,"closing the native palette must restore usable map width")
    work.map.symbolsUI.currentTool={}; work:layout(); work:sync()
    assert(not work.header.visible and not work.left.visible and not work.right.visible and not work.guidance.visible,"an active native drawing tool keeps its separate input priority")
end)

test("inspector explains matched fields and evidence without exposing the match tree",function()
    local id="distribution:"..string.rep("LongCanonicalToken",30)
    local work=renderableWorkspace({mode="Explore",clock={gameHours=30},sources={{id="native",name="Active game"}},
        inspector={entity={id=id,name="Ambulance supplies",kind="distribution",properties={sourcePath="Internal.Path"},claims={{evidence="possible_source",sourceId="native",applicability="applicable",certainty="conditional",observedGameHours=20}}},
            matchedBy={{field="name",operator="matches",claimIds={"private-claim"},detail="ID/name/alias/remembered item"}}}})
    work:sync()
    local shown=table.concat(work.rightLines," ")
    for _,expected in ipairs({"Matched fields name","Possible source","Active game","Applicability applicable","Age in game hours 10","Uncertainty conditional"}) do assert(shown:find(expected,1,true),"inspector omits "..expected) end
    for _,internal in ipairs({"claimIds","private-claim","Internal.Path","operator"}) do assert(not shown:find(internal,1,true),"summary exposes "..internal) end
    for _,line in ipairs(work.rightLines) do assert(getTextManager():MeasureStringX(UIFont.Small,line)<=work.right.width-28,"a long evidence token must wrap within the inspector") end
    assert(work.inspectorText:find(id,1,true) and work.inspectorText:find("Internal.Path",1,true),"full scrollable details must retain canonical identifiers and source detail")
end)

test("result and map labels fit measured space without splitting Unicode scalars",function()
    local Text=require "KnoxAtlas/Text"; local Json=require "KnoxAtlas/Json"
    local title=string.rep(assert(Text.fromCodepoint(233))..assert(Text.fromCodepoint(128678)),40)
    local view={settings={values=Settings.defaults()},selection={},map={markers={{id="unicode",evidence="annotation",point={x=50,y=50},label=title}}}}
    local drawn={}; local map={width=300,height=200,mapAPI={worldToUIX=function(_,x) return x end,worldToUIY=function(_,_,y) return y end},drawRect=function() end,drawRectBorder=function() end,
        drawText=function(_,text,x) drawn[#drawn+1]={text=text,width=300-x-12} end}
    Overlay.draw(map,view)
    assert(#drawn==1 and drawn[1].text~=title)
    for _,row in ipairs(drawn) do assert(Json.encode(row.text),"a truncated map label must remain valid Unicode"); assert(getTextManager():MeasureStringX(UIFont.Small,row.text)<=row.width) end
    local work=workspace(view); local list=classes.KnoxAtlasVirtualList:new(0,0,220,100,work,"results")
    list:setRows({{id="unicode",name=title,subtitle=title}})
    local old=ISPanelJoypad.prerender; ISPanelJoypad.prerender=function() end
    local texts={}; list.setStencilRect=function() end; list.clearStencilRect=function() end; list.drawRect=function() end; list.drawRectBorder=function() end; list.drawTextRight=function() end
    list.drawText=function(_,text,x) texts[#texts+1]={text=text,x=x} end
    list:prerender(); ISPanelJoypad.prerender=old
    assert(#texts>=3 and texts[3].text=="Route","the result navigation action must have a readable label")
    for i=1,2 do assert(Json.encode(texts[i].text),"a result label must retain complete Unicode scalars"); assert(getTextManager():MeasureStringX(UIFont.Small,texts[i].text)<=128,"title and subtitle must leave room for the separate route action") end
end)

test("scaled form descriptions labels and fields use native font metrics",function()
    local original=getTextManager
    getTextManager=function() return {MeasureStringX=function(_,_,text) return #text*10 end,getFontHeight=function() return 32 end} end
    local work=formWorkspace({})
    work:form("Scaled",{{key="name",label="A long field label that wraps within a scaled form",value="Draft"}},{{label="Close",run=function() end}},"First line\nSecond line")
    local sheet=work.sheet; local labels={}
    for _,child in ipairs(sheet.body.children) do if child.name then labels[#labels+1]=child end end
    assert(labels[2].y-labels[1].y>=32 and labels[1].height>=32,"scaled description lines cannot overlap")
    local control=sheet.controls.name.control; local last=labels[#labels]
    assert(control.height>=44 and control.y>=last.y+32,"scaled field text and its preceding label must fit")
    assert(sheet.body.height>0 and sheet.body:getScrollHeight()>sheet.body.height,"scaled fields remain reachable through the native scroll body")
    getTextManager=original
end)

local function builderWorkspace(text)
    local work,app=workspace({results={rows={{properties={weight={value=3,unit="kg"},customRating=4}}},facets={category={values={Tool=1},partial=true,unknown=2}}}})
    work.search=ISTextEntryBox:new(text,0,0,400,28); work.closeSheet=function() end
    work.browser=function(self,title,rows,pick)
        self.builderRows=rows; self.builderPick=pick
        self.builderSheet={body=element(0,0,500,350)}
        return self.builderSheet,element(0,0,450,250)
    end
    return work,app
end

test("removing nested query children normalizes empty and unary drafts without running them",function()
    for _,expression in ipairs({'ALL(kind IN (item)) WITHIN building','NOT (kind IN (item))'}) do
        local work,app=builderWorkspace(expression)
        local original=assert(require("KnoxAtlas/Query").parse(expression)); local before=assert(require("KnoxAtlas/Query").format(original))
        work:showQueryBuilder(original); work.builderPick(work.builderRows[2]); activate(work,"Remove")
        assert(#work.builderRows==1 and work.builderRows[1].node.type=="text" and work.builderRows[1].node.value=="","removing the only predicate must leave a valid empty query")
        assert(app.action==nil and require("KnoxAtlas/Query").format(original)==before,"draft editing must not mutate the supplied AST or execute a query")
        work.builderSheet.body.children[1]:forceClick()
        assert(app.action.type=="setQueryAst" and require("KnoxAtlas/Query").format(app.action.ast),"Apply must submit a valid normalized query")
    end
    local work=builderWorkspace('kind IN (item) AND (name = "Nails" OR category = "Tool")')
    work:showQueryBuilder(); work.builderPick(work.builderRows[5]); activate(work,"Remove")
    local ast=work.builderRows[1].node
    assert(ast.type=="and" and ast.children[2].type=="predicate" and ast.children[2].field=="name","a unary ordinary group must collapse to its surviving predicate")
end)

test("typed query conditions preserve numbers booleans units and independent drafts",function()
    local work,app=builderWorkspace('weight <= 3 kg')
    work:showQueryBuilder(); work.builderPick(work.builderRows[1])
    assert(field(work,"literalType").value=="number" and field(work,"value").value=="3" and field(work,"unit").value=="kg")
    activate(work,"Apply typed condition",{value="42.5",unit="kg",indexedField="weight",op="<="})
    local node=work.builderRows[1].node
    assert(node.value.type=="number" and node.value.value==42.5 and node.value.unit=="kg" and app.action==nil)
    work.builderPick(work.builderRows[1]); activate(work,"Apply typed condition",{field="customFlag",indexedField="",op="=",literalType="boolean",value="false",unit=""})
    assert(work.builderRows[1].node.value.value==false and work.builderRows[1].node.value.type=="boolean")
    work.builderPick(work.builderRows[1]); assert(field(work,"value").value=="false","editing a false literal must retain false")
    work:showFilters(); local indexed={}; for _,option in ipairs(field(work,"field").options) do indexed[option]=true end
    assert(indexed.weight and indexed.customRating,"arbitrary indexed numeric fields must be available in the visual picker")
    work:showFacets({category={values={Tool=1},partial=true,unknown=2}})
    local facet; for _,row in ipairs(work.builderRows) do if row.field=="category" then facet=row end end
    assert(facet.subtitle:find("Partial coverage",1,true) and facet.subtitle:find("2 unknown",1,true),"the all-facets browser must disclose partial and unknown coverage")
    work=builderWorkspace('weight IN (1 kg, 2 g, "unknown", false, "")')
    work:showQueryBuilder(); work.builderPick(work.builderRows[1])
    assert(field(work,"literalType").value=="typed","mixed IN values need per-value literal types")
    activate(work,"Apply typed condition")
    local literals=work.builderRows[1].node.values
    assert(#literals==5 and literals[1].type=="number" and literals[1].value==1 and literals[1].unit=="kg")
    assert(literals[2].type=="number" and literals[2].value==2 and literals[2].unit=="g")
    assert(literals[3].type=="string" and literals[3].value=="unknown" and literals[4].type=="boolean" and literals[4].value==false and literals[5].value=="","reopening and applying cannot coerce heterogeneous or empty literals")
end)

test("editing a saved road choice preserves its identity and owning leg",function()
    local anchor={entry={x=20,y=0,z=0},exit={x=40,y=0,z=0},geometry={{x=20,y=0,z=0},{x=40,y=0,z=0}}}
    local choice={id="chosen",fromStopId="a",toStopId="b",mode="must",direction="forward",anchor=anchor,order=3,approvedExceptions={highways=true}}
    local work,app=workspace({plan={stops={{id="a"},{id="b"}},roads={choice}}})
    work:editRoad(choice)
    assert(field(work,"leg").value=="leg-a>b","the editor must reopen the actual owning leg")
    activate(work,"Preview choice",{mode="prefer",direction="reverse"})
    local edit=app.action.edit
    assert(app.action.type=="previewEdit" and edit.type=="updateRoad" and edit.roadId=="chosen","an existing choice must submit a stable-identity update")
    assert(edit.changes.fromStopId=="a" and edit.changes.toStopId=="b" and edit.changes.mode=="prefer" and edit.changes.direction=="reverse")
    assert(choice.mode=="must" and choice.direction=="forward" and choice.order==3 and choice.approvedExceptions.highways,"opening a preview cannot mutate saved intent")
end)

test("settings describe their effects and profile selection advertises only global scope",function()
    for _,spec in ipairs(Settings.schema) do assert(#spec.description>#spec.label+8 and spec.description~=spec.label..".","setting lacks a useful effect explanation "..spec.key) end
    local work,app=workspace({})
    work:editSetting(Settings.byKey["privacy.profile"])
    assert(#field(work,"scope").options==1 and field(work,"scope").value=="global")
    activate(work,"Apply",{value="Separate test profile"}); assert(app.action.scope=="global")
    local resolved,origins,errors=Settings.resolve({["privacy.profile"]="Global"},{["privacy.profile"]="World"},{["privacy.profile"]="Session"})
    assert(resolved["privacy.profile"]=="Global" and origins["privacy.profile"]=="global" and #errors==2,"unsupported layers cannot silently replace the profile selector")
    local spec=Settings.byKey["map.reducedMotion"]
    assert(spec.capability==nil and spec.description:find("cluster zoom",1,true) and spec.description:find("perspective transition",1,true),"Reduced motion must describe its actual Atlas effect and native limit")
end)

test("shortcut changes reject nonexistent native reserved and duplicate bindings",function()
    local oldKeyboard,oldBindings,oldOptions,oldCore=Keyboard,keyBinding,MainOptions,getCore
    Keyboard={KEY_F7=65,KEY_F8=66,KEY_F9=67,KEY_F12=88,KEY_Q=16,KEY_W=17,KEY_NUMPAD1=79}
    keyBinding={{value="[Player Control]"},{value="Forward",key=17},{value="[Inventory]"},{value="Inventory",key=88}}
    MainOptions={keys={{value="Forward",key=16},{value="Inventory",key=88,ctrl=true}}}; getCore=nil
    assert(not Settings.validate("controls.open","W"))
    assert(not Settings.validate("controls.open","Ctrl+W"))
    assert(not Settings.validate("controls.open","Ctrl+THIS_KEY_DOES_NOT_EXIST"))
    assert(not Settings.validate("controls.open","Ctrl+Q"),"a rebound movement key remains reserved")
    assert(not Settings.validate("controls.open","Ctrl+F12"),"a matching native chord must be rejected")
    assert(not Settings.validate("controls.open","Shift+Ctrl+F7",Settings.defaults()),"modifier order cannot hide an Atlas duplicate")
    assert(not Settings.validate("controls.open","Alt+F12",Settings.defaults()),"native actions can consume the key code regardless of Atlas modifiers")
    assert(Settings.validate("controls.open","Alt+NUMPAD1",Settings.defaults()),"existing native keys must not be restricted to a handwritten letter list")
    local parsed=assert(Settings.binding("Shift+Ctrl+F8")); assert(parsed.chord=="Ctrl+Shift+F8" and parsed.key==66)
    Keyboard,keyBinding,MainOptions,getCore=oldKeyboard,oldBindings,oldOptions,oldCore
end)

test("global shortcuts pause for native text entry and focused sheet fields",function()
    local oldKeyboard,oldCore,oldCtrl,oldAlt,oldShift=Keyboard,getCore,isCtrlKeyDown,isAltKeyDown,isShiftKeyDown
    Keyboard={KEY_F7=65,KEY_F8=66,KEY_F9=67}; local focused=true
    getCore=function() return {isDoingTextEntry=function() return focused end} end
    isCtrlKeyDown=function() return true end; isAltKeyDown=function() return false end; isShiftKeyDown=function() return false end
    local handler; Events={OnKeyPressed={Add=function(value) handler=value end,Remove=function() handler=nil end}}
    local view={settings={values=Settings.defaults()},execution={status="active"},plan={stops={}},guidance={}}
    local app={playerNum=0,view=function() return view end,dispatch=function(self,action) self.action=action; return true end}
    local detach=UI.install(app)
    handler(Keyboard.KEY_F8); assert(app.action==nil,"typing in any native text control must suppress a global recenter")
    focused=false; handler(Keyboard.KEY_F8); assert(app.action.type=="recenter","the same shortcut must act again after text entry ends")
    detach()
    local work=workspace({}); work.search={isFocused=function() return false end}; work.sheet={controls={note={control={isFocused=function() return true end}}}}
    assert(work:hasTextFocus(),"sheet entries must participate even when the main search is not focused")
    Keyboard,getCore,isCtrlKeyDown,isAltKeyDown,isShiftKeyDown=oldKeyboard,oldCore,oldCtrl,oldAlt,oldShift
end)

test("guidance renders the current vehicle-relative maneuver",function()
    local work=workspace({settings={values=Settings.defaults()},guidance={reversing=true,maneuver={kind="left",vehicleRelativeKind="right",instruction="Turn left",distanceTiles=40}}})
    local panel=element(0,0,440,220); local drawn={}
    panel.setStencilRect=function() end; panel.clearStencilRect=function() end; panel.drawText=function(_,text) drawn[#drawn+1]=text end
    local old=ISPanelJoypad.prerender; ISPanelJoypad.prerender=function() end
    work:drawGuidance(panel); ISPanelJoypad.prerender=old
    assert(drawn[1]=="Reversing | Turn right","guidance must follow vehicle orientation rather than repeat the graph-relative turn")
end)

test("road intervals follow bends and retain the source identity without changing native geometry",function()
    local source={id="native-corridor",geometry={{x=0,y=0,z=1},{x=100,y=0,z=1},{x=100,y=100,z=1}},anchor={sourceId="local",nativeRoadId="Nav-17",contextSignature="junctions",mapSignature="world",width=12,permittedDirection="forward"}}
    local section=assert(Overlay.interval(source,75,125))
    assert(#section.geometry==3 and section.geometry[1].x==75 and section.geometry[1].y==0)
    assert(section.geometry[2].x==100 and section.geometry[2].y==0 and section.geometry[3].x==100 and section.geometry[3].y==25)
    assert(section.anchor.entry.z==1 and section.anchor.exit.z==1 and section.anchor.nativeRoadId=="Nav-17" and section.anchor.width==12 and section.anchor.permittedDirection=="forward")
    assert(#source.geometry==3 and source.anchor.entry==nil and source.geometry[1].x==0,"interval drafts must not mutate the native road")
    assert(not Overlay.interval(source,125,75) and not Overlay.interval(source,-1,20) and not Overlay.interval(source,20,201))
    local extended=assert(Overlay.interval(section,25,175)); assert(extended.geometry[1].x==25 and extended.geometry[3].y==75,"handles can extend beyond the initial short interval")
end)

test("overlapping roads retain every nearby candidate and disclose its actual floor",function()
    local roads={}
    for i,z in ipairs({0,0,1}) do roads[i]={id="road-"..i,label="Road "..i,explored=true,geometry={{x=0,y=i==2 and 4 or 0,z=z},{x=100,y=i==2 and 4 or 0,z=z}},anchor={contextSignature="native-"..i}} end
    local map={mapAPI={worldToUIX=function(_,x) return x end,worldToUIY=function(_,_,y) return y end}}
    local view={map={roads=roads,floor=0},settings={values=Settings.defaults()}}
    local candidates=Overlay.roadCandidates(map,50,1,view)
    assert(#candidates==3,"parallel and vertically overlapping roads must remain separate choices")
    local hit=Overlay.hitTest(map,50,1,view); assert(hit.kind=="road" and #hit.candidates==3)
    local work=workspace(view); work.browser=function(self,_,rows,choose) self.candidates=rows; self.choose=choose end
    work:chooseRoad(nil,candidates)
    assert(#work.candidates==3 and work.candidates[2].subtitle:find("Floor 1",1,true),"candidate labels must distinguish the elevated road")
end)

test("entry and exit forms preview the selected interval on the owning leg",function()
    local plan=assert(Routing.newPlan({{id="depot",point={x=100,y=100,z=0}}},{mode="fixed",point={x=0,y=0,z=0}},{}))
    local source={id="bent",geometry={{x=0,y=0,z=0},{x=100,y=0,z=0},{x=100,y=100,z=0}},anchor={sourceId="local",nativeRoadId="native-23",contextSignature="bent"}}
    local work,app=workspace({plan=plan,map={roads={source}}})
    work:editRoad(source); activate(work,"Preview choice",{entry=75,exit=125,direction="reverse",mode="must"})
    local choice=app.action.edit.choice
    assert(choice.fromStopId=="origin" and choice.toStopId=="stop-1" and choice.direction=="reverse")
    assert(choice.anchor.entry.x==75 and choice.anchor.entry.y==0 and choice.anchor.exit.x==100 and choice.anchor.exit.y==25 and #choice.anchor.geometry==3)
    assert(choice.anchor.nativeRoadId=="native-23" and #plan.roads==0)
    app.action=nil; activate(work,"Preview choice",{entry=125,exit=75})
    assert(app.action==nil and work.status:find("nonempty interval",1,true),"invalid interval input must preserve the form and dispatch nothing")
end)

test("route shaping uses the moved release point and does not treat a road click as a drag",function()
    local view={mode="Plan",plan={revision=1,stops={},calculation={legs={{id="leg-origin>depot",fromStopId="origin",toStopId="depot"}}}},map={roads={{id="target-road",explored=true,geometry={{x=0,y=80,z=0},{x=300,y=80,z=0}},anchor={contextSignature="target"}}},route={{id="leg-origin>depot",geometry={{x=0,y=50,z=0},{x=300,y=50,z=0}}}}},settings={values=Settings.defaults()}}
    view.settings.values["controls.shapeDrag"]=true
    local work,app,detach=exportWorkspace(view); local map=work.map; local mx,my=50,50
    map.mapAPI={worldToUIX=function(_,x) return x end,worldToUIY=function(_,_,y) return y end,uiToWorldX=function(_,x) return x end,uiToWorldY=function(_,_,y) return y end}
    map.getMouseX=function() return mx end; map.getMouseY=function() return my end
    work.browser=function(self,_,rows,choose) self.candidates=rows; self.choose=choose end
    map:onMouseDown(50,50); map:onMouseUp(50,50)
    assert(work.candidates==nil and app.action==nil,"an unmoved route click cannot create a shaping edit")
    map:onMouseDown(50,50); mx,my=200,80; map:onMouseMove(150,30)
    assert(work.candidates==nil and app.action==nil,"pointer movements must not request route calculations")
    map:onMouseUp(200,80)
    assert(#work.candidates==1 and work.candidates[1].id=="target-road")
    local road=work.candidates[1].road
    assert(road.anchor.entry.x==160 and road.anchor.exit.x==240 and road.anchor.entry.y==80,"the bounded interval must center on the release road, not the initial click")
    work.choose(work.candidates[1]); assert(field(work,"leg").value=="leg-origin>depot")
    detach()
end)

test("map interval handles move along source geometry and reopen the numeric review",function()
    local road={id="road",explored=true,geometry={{x=0,y=0,z=0},{x=100,y=0,z=0},{x=100,y=100,z=0}},anchor={contextSignature="road",nativeRoadId="N1"}}
    local plan=assert(Routing.newPlan({{id="depot",point={x=100,y=100,z=0}}},{mode="fixed",point={x=0,y=0,z=0}},{}))
    local view={plan=plan,map={roads={road}},settings={values=Settings.defaults()}}
    local work,app,detach=exportWorkspace(view); local map=work.map; local mx,my=75,0
    map.mapAPI={worldToUIX=function(_,x) return x end,worldToUIY=function(_,_,y) return y end,uiToWorldX=function(_,x) return x end,uiToWorldY=function(_,_,y) return y end}
    map.getMouseX=function() return mx end; map.getMouseY=function() return my end
    work:editRoad(assert(Overlay.interval(road,75,125)))
    map:onMouseDown(75,0); mx,my=25,0; map:onMouseMove(-50,0)
    assert(work.roadEdit.road.anchor.entry.x==25 and work.roadEdit.road.anchor.exit.y==25)
    map:onMouseUp(25,0)
    assert(field(work,"entry").value==25 and field(work,"exit").value==125 and work.roadEdit.road.anchor.nativeRoadId=="N1")
    assert(app.action.type=="inspectRoad","moving a handle must not start a graph search or apply a route")
    map.symbolsUI={currentTool={}}
    map:onMouseDown(25,0); mx,my=80,0; map:onMouseMove(55,0); map:onMouseUp(80,0)
    assert(field(work,"entry").value==25,"a native drawing tool must keep its input priority")
    detach()
end)

test("keyboard and controller reorders accumulate on the visible candidate order",function()
    local plan=assert(Routing.newPlan({{id="a",point={x=10,y=0,z=0}},{id="b",point={x=20,y=0,z=0}},{id="c",point={x=30,y=0,z=0}},{id="d",point={x=40,y=0,z=0}}},{mode="fixed",point={x=0,y=0,z=0}},{}))
    for index,id in ipairs({"a","b","c","d"}) do plan.stops[index].id=id end
    local view={plan=plan,settings={values=Settings.defaults()}}
    local work,app=workspace(view); local calls=0
    app.dispatch=function(_,action)
        assert(action.type=="previewEdit"); calls=calls+1
        local source=action.previewId and view.preview.plan or view.plan
        if calls>1 then assert(action.previewId==view.preview.id,"the next move must identify the current preview") end
        local candidate=assert(Routing.edit(source,action.edit))
        view.preview={id="preview-"..calls,kind="edit",inputRevision=plan.revision,plan=candidate,status="running"}; return true
    end
    local list=setmetatable({workspace=work,kind="route",rows={{id="d",stopIndex=4}},cursor=1,reorder=true},{__index=classes.KnoxAtlasVirtualList})
    isCtrlKeyDown=function() return true end
    list:onKeyRelease(Keyboard.KEY_UP); list:onKeyRelease(Keyboard.KEY_UP); list:onJoypadDirLeft()
    assert(view.preview.plan.stops[1].id=="d" and view.preview.plan.stops[2].id=="a" and view.plan.stops[4].id=="d" and calls==3)
    view.preview.kind="load"
    local _,id=work:editPlan(); assert(id==nil,"a load preview is not an editable reorder draft")
end)

test("atomic shortcut swaps resolve independently of table traversal order",function()
    local global={["controls.open"]="Ctrl+F8",["controls.recenter"]="Ctrl+F7"}
    local values,origins,errors=Settings.resolve(global)
    assert(values["controls.open"]=="Ctrl+F8" and values["controls.recenter"]=="Ctrl+F7" and #errors==0)
    assert(origins["controls.open"]=="global" and origins["controls.recenter"]=="global")
    local duplicate={["controls.open"]="Alt+F12",["controls.recenter"]="Alt+F12"}
    values,origins,errors=Settings.resolve(duplicate)
    assert(values["controls.open"]==Settings.byKey["controls.open"].default and values["controls.recenter"]==Settings.byKey["controls.recenter"].default and #errors==2,"both conflicting overrides must fall back deterministically")
end)

test("native custom bindings disable only conflicting Atlas defaults with visible reasons",function()
    local oldKeyboard,oldBindings,oldOptions,oldCore=Keyboard,keyBinding,MainOptions,getCore
    Keyboard={KEY_F7=65,KEY_F8=66,KEY_F9=67}; MainOptions=nil; getCore=nil
    keyBinding={{value="Custom native action",key=65}}
    local values,origins,errors=Settings.resolve()
    assert(values["controls.open"]=="" and values["controls.search"]=="" and origins["controls.open"]=="disabled")
    assert(values["controls.recenter"]=="Ctrl+F8" and values["controls.stop"]=="Ctrl+F9" and #errors==2)
    assert(errors[1].error:find("Custom native action",1,true) and Settings.validate("controls.open","",values),"a disabled shortcut must explain the native conflict and remain configurable")
    Keyboard,keyBinding,MainOptions,getCore=oldKeyboard,oldBindings,oldOptions,oldCore
end)

test("road direction controls update the map arrows without applying the draft",function()
    local road={id="road",geometry={{x=20,y=0,z=0},{x=40,y=0,z=0}},anchor={entry={x=20,y=0,z=0},exit={x=40,y=0,z=0}}}
    local work,app=workspace({plan={stops={{id="depot"}},roads={}},map={roads={road}}})
    work:editRoad(road)
    local sheet=work.dialog.sheet
    sheet.controls.direction.control.onChange(nil,{selected=3})
    assert(work.roadEdit.direction=="reverse")
    local drawn={}; local map={mapAPI={worldToUIX=function(_,x) return x end,worldToUIY=function(_,_,y) return y end},
        drawLine2=function(_,ax,ay,bx,by) drawn[#drawn+1]={ax=ax,ay=ay,bx=bx,by=by} end,drawRect=function() end,drawRectBorder=function() end,drawText=function() end}
    Overlay.drawEdit(map,work.roadEdit)
    assert(#drawn==3 and drawn[2].ax>drawn[2].bx and drawn[3].ax>drawn[3].bx,"the reverse arrow must point from B toward A")
    assert(app.action.type=="inspectRoad","direction previews must not calculate or apply")
end)

test("a rejected shortcut override explains its fallback in the actual setting editor",function()
    local work=workspace({settings={values=Settings.defaults(),origins={["controls.open"]="disabled"},errors={{key="controls.open",scope="default",error="Conflicts with native action Camera"}}}})
    work.app:view().settings.values["controls.open"]=""
    work:editSetting(Settings.byKey["controls.open"])
    assert(work.dialog.description:find("Conflicts with native action Camera",1,true) and work.dialog.description:find("Atlas map button remains available",1,true))
end)

test("full route preferences preview an independently specified origin and round trip",function()
    local graph=finish(Routing.graphJob({{id="road",points={{x=0,y=0,z=0},{x=100,y=0,z=0}},properties={highway=false,surface="paved"}}}))
    local plan=assert(Routing.newPlan({{id="depot",point={x=100,y=0,z=0}}},{mode="fixed",point={x=0,y=0,z=0}},{objective="shortest",excludedRegions={"keep-region"}},{id="world"}))
    local work,app=workspace({plan=plan,map={position={x=10,y=0,z=0}}})
    work:routePreferences()
    for _,key in ipairs({"route.turnPenalty","route.uTurnPenalty","route.staticRisk","route.observedRisk","route.distanceWeight","route.riskWeight","vehicle.manualProfile","vehicle.trailer","navigation.arrivalRadius","originMode","returnToOrigin","excludedRegions"}) do assert(field(work,key),"missing route control "..key) end
    activate(work,"Preview preferences",{objective="balanced",originMode="fixed",originX=10,originY=0,originZ=0,returnToOrigin=true,
        ["route.turnPenalty"]=0,["route.uTurnPenalty"]=0,["route.distanceWeight"]=2,["route.timeWeight"]=0,["route.fuelWeight"]=0,["route.riskWeight"]=0})
    local candidate=assert(Routing.edit(plan,app.action.edit))
    local result=finish(Routing.calculateJob(graph,candidate,{suppressAlternatives=true}))
    assert(result.feasible and result.distanceTiles==180 and result.returnStop.target.x==10,"a fixed origin at 10 visits 100 and returns 90+90 tiles")
    assert(candidate.settings.excludedRegions[1]=="keep-region" and candidate.settings.weights.distance==2 and plan.origin.point.x==0 and plan.settings.returnToOrigin==nil)
end)

test("manual vehicle preferences require an explicit script and remain route-local",function()
    local plan=assert(Routing.newPlan({{point={x=100,y=0,z=0}}},{mode="current"},{objective="shortest"}))
    local work,app=workspace({plan=plan})
    work:routePreferences(); activate(work,"Preview preferences",{vehiclePreference="manual"})
    assert(app.action==nil and work.status:find("manual vehicle script",1,true))
    activate(work,"Preview preferences",{vehiclePreference="manual",["vehicle.manualProfile"]="Base.PickUpTruck",["vehicle.trailer"]="manual",["vehicle.fuelReserve"]=25})
    assert(app.action.edit.vehicleProfile.preference=="manual" and app.action.edit.settings["vehicle.autoDetect"]==false and app.action.edit.settings["vehicle.manualProfile"]=="Base.PickUpTruck")
    assert(app.action.edit.settings["vehicle.trailer"]=="manual" and app.action.edit.settings["vehicle.fuelReserve"]==25)
    assert(plan.vehicleProfile.preference==nil and work.app:view().settings.values["vehicle.autoDetect"]==true)
end)

test("closure controls block a real route and retain unrelated closures until explicit removal",function()
    local graph=finish(Routing.graphJob({{id="road",points={{x=0,y=0,z=0},{x=100,y=0,z=0}}}}))
    local plan=assert(Routing.newPlan({{point={x=100,y=0,z=0}}},{mode="fixed",point={x=0,y=0,z=0}},{objective="shortest"}))
    local existing={label="Other floor",x=50,y=0,z=1,radius=5}; plan.blocks={existing}
    local work,app=workspace({plan=plan,map={position={x=50,y=0,z=0}}})
    work:editBlock(); activate(work,"Preview closure",{label="Blocked gate",shape="circle",x=50,y=0,z=0,radius=5})
    local candidate=assert(Routing.edit(plan,app.action.edit))
    assert(#candidate.blocks==2 and candidate.blocks[1].z==1 and #plan.blocks==1)
    local result=finish(Routing.calculateJob(graph,candidate,{suppressAlternatives=true}))
    assert(not result.feasible,"a radius-five closure centered on the only road must prevent passage")
    work.app:view().plan=candidate; work:editBlock(candidate.blocks[2],2); activate(work,"Remove closure")
    local cleared=assert(Routing.edit(candidate,app.action.edit))
    result=finish(Routing.calculateJob(graph,cleared,{suppressAlternatives=true})); assert(result.feasible and result.distanceTiles==100 and #cleared.blocks==1)
    work:editBlock(); app.action=nil; activate(work,"Preview closure",{shape="rectangle",x=10,y=10,x2=5,y2=20,z=0})
    assert(app.action==nil and work.status:find("maxima",1,true),"a reversed rectangle must preserve the draft and report its error")
end)

test("saved routes always offer current settings and enumerate every changed preference",function()
    local view={settings={values=Settings.defaults()}}
    view.settings.values["library.loadSettings"]="saved"
    local plan={id="saved",name="Cross-town",origin={mode="current"},vehicleProfile={preference="current"},stops={},roads={},settings={objective="fuel",["route.turnPenalty"]=15,["route.staticRisk"]=true,["vehicle.fuelReserve"]=30,["navigation.arrivalRadius"]=20}}
    local work,app=workspace(view)
    work:libraryActions(plan)
    assert(field(work,"settings").value=="saved")
    for _,name in ipairs({"Route objective","Turn penalty","Use static population priors","Fuel reserve","Arrival radius"}) do assert(work.dialog.description:find(name,1,true),"comparison must include "..name) end
    activate(work,"Load preview",{settings="current"})
    assert(app.action.type=="loadPlan" and app.action.settings=="current" and app.action.preview==true)
    work:libraryActions(plan); activate(work,"More"); activate(work,"Append stops")
    assert(app.action.type=="loadPlan","append without a receiving route cannot replace the route or start a load")
    view.plan={id="receiving",revision=1,stops={}}; work:libraryActions(plan); activate(work,"More"); activate(work,"Append stops")
    assert(app.action.type=="appendPlan" and app.action.planId=="saved" and app.action.preview==true,"append is a distinct preview transaction")
end)

test("library resume belongs only to the eligible current execution",function()
    local plan={id="saved",revision=4,name="Trip",settings={},scope={id="world"}}
    local view={plan=plan,execution={planId="saved",planRevision=4,scopeId="world",status="paused"},diagnostics={scope={id="world"}}}
    local work,app=workspace(view)
    local eligible=work:resumeEligibility(plan); assert(eligible)
    work:libraryActions(plan); activate(work,"More"); activate(work,"Resume this trip")
    assert(app.action.type=="startTrip" and app.action.mode=="resume")
    for _,change in ipairs({{planRevision=3},{scopeId="another-world"},{planId="other"},{status="finished"},{status="complete"}}) do
        local execution={planId="saved",planRevision=4,scopeId="world",status="paused"}; for key,value in pairs(change) do execution[key]=value end
        view.execution=execution; app.action=nil
        local canResume,reason=work:resumeEligibility(plan); assert(not canResume and #reason>20)
        work:libraryActions(plan); activate(work,"More"); activate(work,"Resume this trip")
        assert(app.action==nil and #work.status>20,"invalid resume must retain the current trip and explain its incompatibility")
    end
end)

test("Mods settings open without a full map and preserve controller focus on close",function()
    local oldAllowed,oldShow,oldMini,oldPZAPI,oldOptions=ISWorldMap.IsAllowed,ISWorldMap.ShowWorldMap,getPlayerMiniMap,PZAPI,package.preload["PZAPI/ModOptions"]
    local launch
    package.preload["PZAPI/ModOptions"]=function() return true end
    PZAPI={ModOptions={getOptions=function() return nil end,create=function()
        return {addDescription=function() end,addButton=function(_,_,_,_,callback) launch=callback end}
    end}}
    ISWorldMap.IsAllowed=function() return false end
    ISWorldMap.ShowWorldMap=function() error("settings must not open a forbidden full map") end
    getPlayerMiniMap=function() return nil end; ISWorldMap_instance=nil
    local managed={}; Element.addToUIManager=function(self) managed[self]=true end; Element.removeFromUIManager=function(self) managed[self]=nil end
    local prior=element(); setJoypadFocus(0,prior)
    local view={settings={values=Settings.defaults()}}
    local app={playerNum=0,view=function() return view end,dispatch=function(self,action) self.action=action; return true end}
    local detach=UI.install(app)
    assert(launch,"the native Mods options must expose the Atlas settings launcher")
    launch()
    local host; for candidate in pairs(managed) do if candidate.app==app then host=candidate end end
    assert(host and host.sheet and getJoypadFocus(0)==host.sheet and ISWorldMap_instance==nil)
    host:editSetting(Settings.byKey["map.opacity"])
    host.sheet.controls.value.control:setText("0.5"); host.sheet.actionButtons[1]:forceClick()
    assert(app.action.type=="setSetting" and app.action.key=="map.opacity" and app.action.value==0.5)
    assert(host.active==false and getJoypadFocus(0)==prior and managed[host]==nil,"closing settings must remove its host and restore the prior visible control")
    assert(UI.openSettings(app)); detach()
    local count=0; for _ in pairs(managed) do count=count+1 end; assert(count==0,"detach removes the settings and compact hosts")
    ISWorldMap.IsAllowed,ISWorldMap.ShowWorldMap,getPlayerMiniMap,PZAPI,package.preload["PZAPI/ModOptions"]=oldAllowed,oldShow,oldMini,oldPZAPI,oldOptions
end)

test("library notes are searchable and list explanations remain above their controls",function()
    local view={library={{id="quiet",name="Camp",notes="Bring the welding mask",tags={"supplies"},modified=1000,stops={},roads={}}},clock={wallMs=121000}}
    local work=formWorkspace(view); work.width=640; work.height=720
    work:showLibrary()
    local sheet=work.sheet; local list
    for _,child in ipairs(sheet.body.children) do if child.kind=="browser" then list=child end end
    assert(list and list.rows[1].subtitle:find("Modified 2 minutes ago",1,true),"last modified must be readable relative time rather than a raw millisecond count")
    sheet.search:setText("welding mask"); sheet.search.onTextChange(); assert(#list.rows==1)
    sheet.search:setText("unmatched"); sheet.search.onTextChange(); assert(#list.rows==0)
    local explanation="Choose the actual road and floor before editing an interval."
    work:browser("Candidates",{{id="one",name="Road"}},function() end,explanation)
    sheet=work.sheet; local labelBottom=0
    for _,child in ipairs(sheet.body.children) do if child.name then labelBottom=math.max(labelBottom,child.y+child.height) end end
    assert(labelBottom>0 and sheet.search.y>=labelBottom,"browser explanations must not be covered by the list search field")
end)

test("one vehicle mode controls route-local detection without contradictory fields",function()
    local plan={settings={["vehicle.autoDetect"]=false,["vehicle.manualProfile"]="Base.StepVan"},vehicleProfile={},origin={mode="current"}}
    local work,app=workspace({plan=plan})
    work:routePreferences()
    assert(field(work,"vehicle.autoDetect")==nil and field(work,"vehiclePreference").value=="manual","the explicit vehicle mode replaces the contradictory auto-detect checkbox")
    activate(work,"Preview preferences"); assert(app.action.edit.settings["vehicle.autoDetect"]==false and app.action.edit.vehicleProfile.preference=="manual")
    activate(work,"Preview preferences",{vehiclePreference="current"}); assert(app.action.edit.settings["vehicle.autoDetect"]==true)
    app.action=nil; work:routeForm({"target"}); activate(work,"Create plan",{vehicle="manual"})
    assert(app.action==nil and work.status:find("Vehicle settings",1,true),"a new manual plan must require the actual configured script")
end)

test("scoped previews name the actual start and retained directional join",function()
    local graph=finish(Routing.graphJob({{id="road",sourceId="native",mapSignature="map",points={{x=0,y=0,z=0},{x=200,y=0,z=0}}}}))
    local plan=assert(Routing.newPlan({{point={x=100,y=0,z=0}},{point={x=200,y=0,z=0}}},{mode="fixed",point={x=0,y=0,z=0}},{objective="shortest"}))
    local previous=finish(Routing.calculateJob(graph,plan,{suppressAlternatives=true}))
    local candidate=assert(Routing.edit(plan,{type="addRoad",choice={fromStopId="origin",toStopId="stop-1",mode="must",direction="forward",
        anchor={sourceId="native",mapSignature="map",z=0,geometry={{x=20,y=0,z=0},{x=40,y=0,z=0}},entry={x=20,y=0,z=0},exit={x=40,y=0,z=0}}}}))
    local calculation=finish(Routing.calculateJob(graph,candidate,{suppressAlternatives=true},{kind="selectedLeg",legId=previous.legs[1].id},previous))
    assert(calculation.feasible and calculation.distanceTiles==200)
    local work=workspace({plan=plan,preview={id="preview",kind="edit",status="ready",plan=candidate,calculation=calculation}})
    work:previewActions()
    assert(work.dialog.description:find("Actual start 0, 0 | Floor 0",1,true))
    assert(work.dialog.description:find("Retained join 100, 0 | Floor 0",1,true),"the retained suffix starts at the first stop, not the road entry or destination")
    assert(work.dialog.description:find("Selected leg",1,true) and work.dialog.description:find("retained direction",1,true))
end)

test("conflicted previews expose concrete resolutions and preserve the original route",function()
    local plan={id="route",revision=1,name="Original",stops={},settings={}}
    local resolutions={"Choose another section.","Remove the selected road choice.","Explicitly change this plan's highway rule."}
    local work,app=workspace({plan=plan,preview={id="conflict",kind="edit",status="conflict",plan=plan,conflicts={{message="The selected highway is excluded.",resolutions=resolutions}},scope={kind="approach",retainedJoin={point={x=90,y=20,z=1}}}}})
    work:previewActions()
    for _,expected in ipairs(resolutions) do assert(work.dialog.description:find(expected,1,true),"resolution omitted "..expected) end
    assert(work.dialog.description:find("Requested join 90, 20 | Floor 1",1,true) and work.dialog.description:find("Actual start Not calculated",1,true),"unresolved scope requests must not be described as resolved boundaries")
    assert(activate(work,"Apply")==false and app.action==nil and plan.name=="Original")
    local opened=false; work.planActions=function() opened=true end
    activate(work,"Edit route"); assert(opened and app.action==nil,"review must lead to explicit edit controls without relaxing a restriction")
end)

test("actual bundled distribution annotations are game references rather than personal notes",function()
    local part=require "KnoxAtlas/BuiltinSnapshotsData/Part01"
    local metadata=require "KnoxAtlas/BuiltinSnapshotsData/Metadata"
    local record
    for _,candidate in ipairs(part.data.records) do if candidate.name=="AmbulanceDriverOutfit" then record=candidate; break end end
    assert(record and record.claims[1].evidence=="annotation" and record.claims[1].applicability=="unknown","the fixture must use the actual shipped public claim")
    local sourceId=record.claims[1].sourceId; local manifest=metadata.data.cache.manifest
    local view={mode="Explore",inspector={entity=record},sources={{id=sourceId,name=manifest.name,manifest=manifest,localData=true}}}
    local work=renderableWorkspace(view); work:sync()
    local shown=table.concat(work.rightLines," ")
    assert(shown:find("Game reference",1,true) and not shown:find("Personal annotation",1,true))
    assert(shown:find("Applicability unknown",1,true) and shown:find("Uncertainty provider_snapshot",1,true))
    assert(work.inspectorText:find(sourceId,1,true) and work.inspectorText:find("Evidence annotation",1,true) and work.inspectorText:find(record.properties.sourcePath,1,true),"full source and evidence detail must remain available")
    view.sources[1].localData=false; work:sync(); shown=table.concat(work.rightLines," ")
    assert(shown:find("Reference annotation",1,true) and not shown:find("Game reference",1,true),"self-declared manifest classes cannot substitute for trusted App provenance")
end)

test("personal annotation labels require the trusted private namespace",function()
    local claim={sourceId="knoxatlas:private",evidence="annotation",applicability="matched",certainty="personal"}
    local view={mode="Explore",inspector={entity={id="waypoint:camp",kind="waypoint",name="My camp",claims={claim}}}}
    local work=renderableWorkspace(view); work:sync()
    assert(table.concat(work.rightLines," "):find("Personal annotation",1,true))
    assert(work.inspectorText:find("Source knoxatlas:private",1,true))
    claim.sourceId="arbitrary_reference_provider"
    view.sources={{id=claim.sourceId,name="Imported public reference",manifest={sourceClass="private"}}}
    work:sync(); local shown=table.concat(work.rightLines," ")
    assert(shown:find("Reference annotation",1,true) and shown:find("Imported public reference",1,true) and not shown:find("Personal annotation",1,true),"a provider cannot become personal evidence by declaring a source class or certainty label")
end)

test("unknown annotation sources retain unknown labels without borrowing another source",function()
    local view={mode="Explore",sources={{id="known-game-source",name="Known game facts",localData=true}},inspector={entity={id="reference",name="Unclassified reference",claims={{evidence="annotation"}}}}}
    local work=renderableWorkspace(view); work:sync(); local shown=table.concat(work.rightLines," ")
    assert(shown:find("Reference annotation",1,true) and shown:find("Unknown source",1,true) and shown:find("Applicability Unknown",1,true))
    assert(not shown:find("Game reference",1,true) and not shown:find("Known game facts",1,true) and not shown:find("Personal annotation",1,true))
    assert(work.inspectorText:find("Source Unknown source",1,true) and work.inspectorText:find("Uncertainty Unknown",1,true))
end)

test("valid modal input replaces an invalid query without an onTextChange callback",function()
    local invalid="kind IN ("; local valid="kind IN (waypoint) AND floor = 0"
    local view={revision=1,mode="Explore",settings={values=Settings.defaults()},results={text=invalid,error="Expected a value",rows={{id="old",name="Last valid row"}},total=1}}
    local work,app=formWorkspace(view); work.active=true; work.map.width=work.width; work.map.height=work.height
    work.search=ISTextEntryBox:new(invalid,0,0,200,28); work.lastObservedText=invalid
    local requests={}
    app.dispatch=function(self,action)
        assert(action.type=="query"); requests[#requests+1]=action.text; self.queryText=action.text
        local ast,err=require("KnoxAtlas/Query").parse(action.text)
        if not ast then return false,err end
        return true
    end
    work:showFilters(); local sheet=work.sheet
    sheet.actionButtons[1]:forceClick()
    assert(work.sheet==sheet and #requests==1 and #sheet.errorLines>0,"the first invalid attempt must retain its draft and show inline feedback")
    local input=sheet.controls.text.control
    input.text=valid; input.internalText=valid
    assert(input:getText()==valid and input:getInternalText()==valid,"both native buffers are current without an onTextChange event, as in the live reproduction")
    sheet.actionButtons[1]:forceClick()
    assert(work.sheet==nil and #requests==2 and requests[2]==valid and app.queryText==valid,"Run must read the current control buffer at click time")
    assert(work.search:getText()==valid and work.status=="Searching...","an accepted modal query must synchronize the main entry before its result view arrives")
    now=1000; work:prerender(); now=2000; work:prerender()
    assert(#requests==2 and app.queryText==valid and work.search:getText()==valid,"the old main-search value cannot be debounced back into the app while its view is stale")
    view.revision=2; work:prerender()
    assert(work.search:getText()==valid and work.status=="Searching...","a newer unrelated cached view must not overwrite an unacknowledged query")
    view.revision=3; view.results.text=valid; view.results.error=nil; view.status="Ready"; work:prerender()
    assert(work.search:getText()==valid and work.status=="Ready" and #requests==2)
    view.revision=4; view.results.text="another explicit query"; work:prerender()
    assert(work.search:getText()=="another explicit query","a completed acknowledgement must release the field for later authoritative queries")
end)

test("AST query submission is synchronized and fresh user typing supersedes its acknowledgement",function()
    local Query=require "KnoxAtlas/Query"
    local view={revision=1,mode="Explore",settings={values=Settings.defaults()},results={text="old",rows={},total=0}}
    local work=renderableWorkspace(view); work.active=true; work.map.width=work.width; work.map.height=work.height
    work.search=ISTextEntryBox:new("old",0,0,200,28); work.lastObservedText="old"
    local ast=assert(Query.parse("kind IN (waypoint)")); local formatted=Query.format(ast)
    work:send({type="setQueryAst",ast=ast})
    assert(work.search:getText()==formatted)
    work.search.text="new user draft"; work.search.internalText="new user draft"
    now=3000; work:prerender()
    assert(work.search:getText()=="new user draft" and work.app.action.type=="setQueryAst","new typing must remain the active draft while an older query completes")
    view.revision=2; view.results.text=formatted
    work:sync(); assert(work.search:getInternalText()=="new user draft","late acknowledgement cannot replace the newer input")
    now=3300; work:prerender()
    assert(work.app.action.type=="query" and work.app.action.text=="new user draft","the next debounced command must use the newer input")
end)

test("submitting the current main query preserves its native caret position",function()
    local text="kind IN (waypoint) AND floor = 0"
    local work,app=workspace({revision=1,results={text=text}})
    local control={text=text,cursor=8,getText=function(self) return self.text end,setText=function(self,value) self.text=value; self.cursor=#value end}
    work.search=control; work.lastObservedText=text
    work:runSearch()
    assert(app.action.type=="query" and app.action.text==text and control.cursor==8,"submitting an unchanged main field cannot reset the editing position")
end)

local function sheetText(sheet)
    local text={}
    for _,child in ipairs(sheet.body.children) do if child.name then text[#text+1]=child.name end end
    return table.concat(text," ")
end

local function browserList(sheet)
    for _,child in ipairs(sheet.body.children) do if child.kind=="browser" then return child end end
    error("browser list unavailable")
end

test("import review observes in-place status changes without exposing staged data",function()
    local preview=setmetatable({id="import-1",kind="waypoints",status="running",summary="Validating private waypoints",warnings={"Current data remains active"}},
        {__index=function(_,key) if key=="value" then error("validated import data is private to App") end end})
    local view={importPreview=preview}; local work,app=formWorkspace(view)
    work:updateDialogs(view)
    local pending=work.sheet
    assert(pending.actionButtons[1].enable==false and sheetText(pending):find("running",1,true))
    pending.actionButtons[1]:forceClick()
    assert(app.action==nil and work.sheet==pending,"a pending import cannot dispatch Apply even if a caller invokes the disabled action")
    preview.status="ready"; preview.summary="Validated waypoints"
    work:updateDialogs(view)
    assert(work.sheet~=pending and work.sheet.actionButtons[1].enable==true and sheetText(work.sheet):find("Validated waypoints",1,true),"mutating one preview object must update the visible review")
    work.sheet.actionButtons[1]:forceClick()
    assert(app.action.type=="import" and app.action.apply and app.action.kind=="waypoints" and app.action.previewId=="import-1")
    view.importPreview={id="legacy-import",kind="settings",summary="Legacy validated preview",warnings={}}
    work:updateDialogs(view)
    assert(work.sheet.actionButtons[1].enable==true,"legacy validated summaries without a status remain applicable")
    work.sheet.actionButtons[1]:forceClick(); assert(app.action.previewId=="legacy-import")
end)

test("async import failures preserve unrelated drafts and remain explicitly reviewable",function()
    local preview={id="import-2",kind="plan",status="running",summary="Validating route",warnings={}}
    local view={importPreview=preview,map={position={x=10,y=20,z=0}}}; local work,app=formWorkspace(view)
    work:updateDialogs(view); work:waypoint()
    local authoring=work.sheet; authoring.controls.name.control:setText("Keep this waypoint draft")
    preview.status="error"; preview.error="The imported route uses a future schema"; preview.summary="Import was not applied"
    work:updateDialogs(view)
    assert(work.sheet==authoring and authoring.controls.name.control:getText()=="Keep this waypoint draft","a completion cannot replace another authoring form")
    work:closeSheet(); work:updateDialogs(view)
    assert(work.sheet.actionButtons[1].enable==false and sheetText(work.sheet):find(preview.error,1,true))
    work.sheet.actionButtons[1]:forceClick(); assert(app.action==nil and work.sheet)
    work:closeSheet(); work:dataActions()
    local list=browserList(work.sheet); local review
    for _,row in ipairs(list.rows) do if row.id=="reviewImport" then review=row end end
    assert(review,"a dismissed pending or failed import must remain discoverable")
    list:activate(review,false,false)
    assert(work.sheet.actionButtons[1].enable==false and sheetText(work.sheet):find(preview.error,1,true))
    app.dispatch=function(self,action) self.action=action; if action.cancel then view.importPreview=nil end; return true end
    work.sheet.actionButtons[2]:forceClick()
    assert(app.action.type=="import" and app.action.cancel and app.action.previewId=="import-2" and work.sheet==nil)
end)

test("native map-note tools defer background review dialogs",function()
    local preview={id="import-3",kind="settings",status="running",summary="Validating settings",warnings={}}
    local view={importPreview=preview,settings={values=Settings.defaults()}}
    local work,app,detach=exportWorkspace(view)
    local layout=Workspace.layout; Workspace.layout=function() end
    UI.update(app); local pending=work.dialog
    work.map.symbolsUI={currentTool={}}
    preview.status="ready"; preview.summary="Validated settings"
    UI.update(app); assert(work.dialog==pending,"a background completion cannot take input from an active native note tool")
    work.map.symbolsUI.currentTool=nil
    UI.update(app); assert(work.dialog~=pending and work.dialog.description:find("Validated settings",1,true))
    Workspace.layout=layout; detach()
end)

test("standalone Mods options keep asynchronous import review usable without a map",function()
    local oldAllowed,oldShow=ISWorldMap.IsAllowed,ISWorldMap.ShowWorldMap
    ISWorldMap.IsAllowed=function() return false end; ISWorldMap.ShowWorldMap=function() error("import review must not open a map") end; ISWorldMap_instance=nil
    local managed={}; Element.addToUIManager=function(self) managed[self]=true end; Element.removeFromUIManager=function(self) managed[self]=nil end
    local view={settings={values=Settings.defaults()}}; local last
    local app={playerNum=0,view=function() return view end,dispatch=function(_,action)
        last=action
        if action.type=="import" and action.preview then view.importPreview={id="standalone-import",kind=action.kind,status="running",summary="Validating waypoints",warnings={}}
        elseif action.type=="import" and action.cancel then view.importPreview=nil
        elseif action.type=="import" and action.apply then view.importPreview.status="applying"; view.importPreview.summary="Preparing imported waypoints" end
        return true
    end}
    local detach=UI.install(app); assert(UI.openSettings(app))
    local host; for candidate in pairs(managed) do if candidate.app==app then host=candidate end end
    host:importData(); local input=host.sheet
    input.controls.kind.control.selected=2; input.controls.text.control:setText('{"schema":1,"kind":"waypoints","records":[]}')
    input.actionButtons[1]:forceClick()
    assert(last.preview and host.active and managed[host] and host.sheet~=input and host.sheet.actionButtons[1].enable==false,"accepted validation must replace its initiating form without closing the standalone host")
    view.importPreview.status="ready"; view.importPreview.summary="Validated waypoints"
    UI.update(app); assert(host.sheet.actionButtons[1].enable==true)
    host.sheet.actionButtons[1]:forceClick()
    assert(last.apply and last.previewId=="standalone-import" and host.active and managed[host] and host.sheet.actionButtons[1].enable==false,"commit preparation remains visible and cannot be applied twice")
    view.importPreview=nil; UI.update(app)
    assert(not host.active and managed[host]==nil,"completion removes the applying review without leaving a stuck modal")
    detach(); ISWorldMap.IsAllowed,ISWorldMap.ShowWorldMap=oldAllowed,oldShow
end)

test("storage recovery exports open the same read-only JSON review in standalone settings",function()
    local oldAllowed,oldShow=ISWorldMap.IsAllowed,ISWorldMap.ShowWorldMap
    ISWorldMap.IsAllowed=function() return false end; ISWorldMap.ShowWorldMap=function() error("recovery must not open a map") end; ISWorldMap_instance=nil
    local managed={}; Element.addToUIManager=function(self) managed[self]=true end; Element.removeFromUIManager=function(self) managed[self]=nil end
    local expected='{"schema":1,"kind":"recovery","record":"global:settings","payload":{"schema":99},"originalText":["preserved"],"originalTextEncoding":"utf8"}'
    local view={settings={values=Settings.defaults()},diagnostics={storageRecovery={{kind="global:settings",state="future",readOnly=true,exportAvailable=true},{kind="world:waypoints",state="error",readOnly=true,exportAvailable=false}}}}
    local last; local app={playerNum=0,view=function() return view end,dispatch=function(_,action) last=action; view.exportText=expected; return true end}
    local detach=UI.install(app); assert(UI.openSettings(app))
    local host; for candidate in pairs(managed) do if candidate.app==app then host=candidate end end
    host:showDiagnostics(); local list=browserList(host.sheet)
    local available,unavailable
    for _,row in ipairs(list.rows) do if row.recovery then if row.recovery.exportAvailable then available=row else unavailable=row end end end
    assert(available.subtitle:find("Unsupported newer schema",1,true) and available.subtitle:find("Read only",1,true))
    list:activate(unavailable,false,false); assert(host.sheet.actionButtons[1].enable==false)
    host.sheet.actionButtons[1]:forceClick(); assert(last==nil,"unavailable recovery bytes cannot dispatch an export")
    host:showDiagnostics(); list=browserList(host.sheet)
    for _,row in ipairs(list.rows) do if row.recovery and row.recovery.exportAvailable then list:activate(row,false,false); break end end
    host.sheet.actionButtons[1]:forceClick()
    assert(last.type=="export" and last.kind=="recovery" and last.record=="global:settings")
    assert(host.active and managed[host] and host.sheet.controls.json.field.readOnly and host.sheet.controls.json.control:getText()==expected)
    local copied; Clipboard={setClipboard=function(value) copied=value end}; host.sheet.actionButtons[1]:forceClick(); assert(copied==expected)
    host.sheet.actionButtons[2]:forceClick(); assert(not host.active and managed[host]==nil)
    Clipboard=nil; detach(); ISWorldMap.IsAllowed,ISWorldMap.ShowWorldMap=oldAllowed,oldShow
end)

test("an explicit comparison takes priority over a background import completion",function()
    local view={importPreview={id="import-4",kind="settings",status="running",summary="Validating",warnings={}}}
    local work,app=formWorkspace(view)
    work:updateDialogs(view); work:selectionActions()
    local list=browserList(work.sheet); local compare
    for _,row in ipairs(list.rows) do if row.id=="compare" then compare=row end end
    app.dispatch=function(_,action)
        assert(action.type=="compareSelection")
        view.comparison={{id="camp",name="Chosen waypoint",kind="waypoint",properties={note="Compare this"}}}
        view.importPreview.status="ready"; view.importPreview.summary="Validated settings"
        return true
    end
    list:activate(compare,false,false)
    local comparison=work.sheet
    assert(browserList(comparison).rows[1].name=="Chosen waypoint")
    work:updateDialogs(view); assert(work.sheet==comparison,"a background completion cannot replace the explicitly requested comparison")
    work:closeSheet(); work:updateDialogs(view)
    assert(work.sheet.actionButtons[1].title=="Apply import" and work.sheet.actionButtons[1].enable==true)
end)

local function uiAppFixture(options)
    options=options or {}
    local App=require "KnoxAtlas/App"; local Storage=require "KnoxAtlas/Storage"; local Json=require "KnoxAtlas/Json"
    local files={}; local io={read=function(path) return files[path],files[path]==nil and "not_found" or nil end,
        write=function(path,text) files[path]=text; return true end,remove=function(path) files[path]=nil; return true end}
    local bridge={mods={},build="ui-fixture",mapRevision=0,sessionMs=0,wallMs=100000,gameHours=10,records=options.records or {},recordSource=options.recordSource,relations=options.relations or {}}
    function bridge:scope() return {id="ui-import",world="ui-world",generation="ui-generation",character="ui-character",maps="ui-map",mods="ui-mods",rules="ui-rules",identityQuality="verified"} end
    function bridge:clock() return {sessionMs=self.sessionMs,wallMs=self.wallMs,gameHours=self.gameHours} end
    function bridge:wallNow() return self.wallMs end
    function bridge:advance() self.sessionMs=self.sessionMs+50; self.wallMs=self.wallMs+50 end
    function bridge:capabilities() return {} end
    function bridge:telemetry() return {position={x=0,y=0,z=0,mapId="ui-map"},sessionMs=self.sessionMs,gameHours=self.gameHours,chosenCruiseTilesPerSecond=self.chosenCruiseTilesPerSecond} end
    function bridge:inventoryObservation() return {events={}} end
    function bridge:takeInspectionEvents() return {} end
    function bridge:endInspection() end
    function bridge:releaseInspectionBindings() end
    function bridge:rules() return {} end
    function bridge:isExplored() return true end
    function bridge:explorationGrid() return 1,"fixture-unit-grid" end
    function bridge:readModFile() return nil,"not_found" end
    function bridge:catalogJob()
        return {key="ui-fixture-catalog",priority=5,signature="ui-empty",cancel=function() end,step=function()
            return {done=true,result={sourceId="local_game",signature="ui-empty",manifest={providerId="local_game",lineageId="ui-data",sourceClass="local",enabled=true},records=self.records,recordSource=self.recordSource,relations=self.relations,coverage={state="fixture"}}}
        end}
    end
    function bridge:mapSourceIdentity() return "ui-native-roads" end
    function bridge:mapJob()
        local road={id="road:ui-main",sourceId="local_streets",mapSignature="ui-map",width=10,points={{x=0,y=0,z=0,mapId="ui-map"},{x=200,y=0,z=0,mapId="ui-map"}},properties={highway=false,paved=true,surface="paved"}}
        return {key="ui-road-source",priority=4,signature="ui-road-source",cancel=function() end,step=function()
            return {done=true,result={roads={road},signature="ui-road-source",nativeIdentity="ui-native-roads",coverage={state="fixture"}}}
        end}
    end
    function bridge:shutdown() end
    local app=App.new(bridge,assert(Storage.new(io,bridge:scope())),{global=options.settings or {}})
    return app
end

test("public App async waypoint import drives the real review consumer to atomic completion",function()
    local app=uiAppFixture()
    local Json=require "KnoxAtlas/Json"
    local work=formWorkspace(app:view()); work.app=app
    local records=Json.array()
    for index=1,200 do records[index]={name="Imported waypoint "..index,note=string.rep("x",80),point={x=index,y=0,z=0,mapId="ui-map"},visible=true} end
    local text=assert(Json.encode({schema=1,kind="waypoints",records=records})); assert(#text>16384)
    work:importData(); local input=work.sheet
    input.controls.kind.control.selected=2; input.controls.text.control:setText(text); input.actionButtons[1]:forceClick()
    assert(app:view().importPreview.status=="running" and app:view().importPreview.value==nil and #app:view().waypoints==0)
    assert(work.sheet~=input and work.sheet.actionButtons[1].enable==false)
    for _=1,10000 do
        app:tick(); work:updateDialogs(app:view())
        if app:view().importPreview.status~="running" then break end
    end
    assert(app:view().importPreview.status=="ready" and #app:view().waypoints==0,"validation must leave the current waypoints unchanged")
    assert(work.sheet.actionButtons[1].enable==true)
    work.sheet.actionButtons[1]:forceClick()
    assert(app:view().importPreview.status=="applying" and #app:view().waypoints==0 and work.sheet.actionButtons[1].enable==false)
    for _=1,10000 do
        app:tick(); work:updateDialogs(app:view())
        if not app:view().importPreview and #app:view().diagnostics.jobs.queued==0 then break end
    end
    assert(app:view().importPreview==nil and work.sheet==nil and #app:view().waypoints==200)
    assert(app:view().waypoints[1].name=="Imported waypoint 1" and app:view().waypoints[200].point.x==200)
    app:shutdown()
end)

test("world search visibility follows actual workspace transitions only once",function()
    local oldMap,oldMini,oldPlayer,oldLayout,oldRelease=ISWorldMap_instance,getPlayerMiniMap,getSpecificPlayer,Workspace.layout,Workspace.releaseFocus
    Workspace.layout=function() end; Workspace.releaseFocus=function() end
    getPlayerMiniMap=function() return nil end; getSpecificPlayer=function() return {} end
    local managed={}; Element.addToUIManager=function(self) managed[self]=true end; Element.removeFromUIManager=function(self) managed[self]=nil end
    local map=element(0,0,1280,720); map.playerNum=0; map.visible=false
    map.close=function(self) self:setVisible(false); return "closed" end
    ISWorldMap_instance=map
    local view={mode="Memory",settings={values=Settings.defaults()},results={text="remembered tools"}}
    local calls={}; local app={playerNum=0,view=function() return view end,dispatch=function(_,action)
        assert(action.type=="searchVisibility"); calls[#calls+1]=action.visible; return true
    end}
    local detach=UI.install(app); local work=map.children[1]
    assert(#calls==0,"a hidden installed map must not request its empty/default query")
    map:setVisible(true); UI.update(app); assert(#calls==1 and calls[1]==true)
    UI.update(app); view.mode="Explore"; UI.update(app); assert(#calls==1,"repeated updates and mode display changes cannot resend the same visibility")
    work:setActive(false); assert(#calls==2 and calls[2]==false)
    work:setActive(false); UI.update(app); assert(#calls==2)
    work:setActive(true); assert(#calls==3 and calls[3]==true)
    map.symbolsUI={currentTool={}}; UI.update(app); assert(#calls==4 and calls[4]==false)
    UI.update(app); assert(#calls==4)
    map.symbolsUI.currentTool=nil; UI.update(app); assert(#calls==5 and calls[5]==true)
    assert(map:close()=="closed" and #calls==6 and calls[6]==false)
    UI.update(app); assert(#calls==6)
    map:setVisible(true); UI.update(app); assert(#calls==7 and calls[7]==true)
    getSpecificPlayer=function() return nil end; UI.update(app); assert(#calls==8 and calls[8]==false)
    UI.update(app); assert(#calls==8)
    getSpecificPlayer=function() return {} end; UI.update(app); assert(#calls==9 and calls[9]==true)
    detach(); assert(#calls==10 and calls[10]==false,"detaching a visible workspace must cancel automatic world search")
    assert(#map.children==0,"detach restores the native map's original children")
    local count=0; for _ in pairs(managed) do count=count+1 end; assert(count==0)
    ISWorldMap_instance,getPlayerMiniMap,getSpecificPlayer,Workspace.layout,Workspace.releaseFocus=oldMap,oldMini,oldPlayer,oldLayout,oldRelease
end)

test("minimap guidance and standalone settings do not activate world search",function()
    local oldMap,oldMini,oldPlayer=ISWorldMap_instance,getPlayerMiniMap,getSpecificPlayer
    ISWorldMap_instance=nil; getSpecificPlayer=function() return {} end
    local mini=element(0,0,200,160); mini.playerNum=0
    getPlayerMiniMap=function() return {inner=mini} end
    local managed={}; Element.addToUIManager=function(self) managed[self]=true end; Element.removeFromUIManager=function(self) managed[self]=nil end
    local calls={}; local view={settings={values=Settings.defaults()},execution={status="paused"},guidance={},plan={stops={}}}
    local app={playerNum=0,view=function() return view end,dispatch=function(_,action) calls[#calls+1]=action; return true end}
    local detach=UI.install(app); UI.update(app)
    assert(UI.openSettings(app)); UI.update(app)
    assert(#calls==0,"visible native minimap, compact guidance and preference search are not world result search")
    detach(); assert(#calls==0)
    ISWorldMap_instance,getPlayerMiniMap,getSpecificPlayer=oldMap,oldMini,oldPlayer
end)

local function reviewPlan(mapId)
    local plan=assert(Routing.newPlan({{label="Clinic",point={x=100,y=0,z=0,mapId=mapId}}},{mode="current"},{objective="shortest"},{id="review-world",maps=mapId}))
    plan.stops[1].id="target"; return plan
end

test("a first load candidate edits stable rows without creating or mutating the current draft",function()
    local candidate=reviewPlan("current"); local preview={id="load-edit",kind="load",status="waiting",plan=candidate,coordinateIssues={}}
    local view={preview=preview,diagnostics={scope={id="world",maps="current"}}}; local work,app=workspace(view)
    work.browser=function(self,_,rows,pick) self.rows=rows; self.pick=pick end
    work:previewElements(preview)
    local row; for _,value in ipairs(work.rows) do if value.stop then row=value end end
    work.pick(row); activate(work,"Preview changes",{label="Changed candidate"})
    assert(app.action.type=="previewEdit" and app.action.previewId=="load-edit" and app.action.edit.stopId=="target")
    assert(app.action.edit.changes.label=="Changed candidate" and candidate.stops[1].label=="Clinic" and view.plan==nil)
    work:editStop(candidate.stops[1],1,{previewId="load-edit"}); activate(work,"More")
    for _,action in ipairs(work.dialog.actions) do assert(action.label~="Skip this trip" and action.label~="Confirm objective","candidate editing cannot mutate the active execution") end
    activate(work,"Remove"); assert(app.action.previewId=="load-edit" and app.action.edit.type=="removeStop")
end)

test("coordinate review reads current input and fences each fresh staged preview",function()
    local current=reviewPlan("current"); current.id="current-route"
    local saved=reviewPlan("old-map"); saved.stops[1].target.z=nil
    local preview={id="coordinate-1",kind="load",status="needs_review",plan=saved,coordinateIssues={{kind="stopTarget",stopId="target",message="Resolve the saved target"}}}
    local view={plan=current,preview=preview,map={position={x=20,y=30,z=0}},diagnostics={scope={id="world",maps="current"}}}
    local work,app=workspace(view); work.browser=function(self,_,rows,pick) self.rows=rows; self.pick=pick end
    app.dispatch=function(self,action)
        self.action=action
        if action.type=="resolvePreviewCoordinate" then
            assert(action.previewId=="coordinate-1" and action.issueIndex==1)
            local changed=assert(Routing.edit(saved,{type="updateStop",stopId="target",changes={target={x=action.point.x,y=action.point.y,z=action.point.z,mapId="current"}}}))
            view.preview={id="coordinate-2",kind="load",status="waiting",plan=changed,coordinateIssues={},edited=true}
        end
        return true
    end
    work:previewElements(preview)
    local stopRow; for _,row in ipairs(work.rows) do if row.stop then stopRow=row end end
    work.pick(stopRow)
    assert(work.rows[1].issue.kind=="stopTarget" and app.action==nil,"metadata editing cannot silently reinterpret unresolved target coordinates")
    work:previewActions(); assert(activate(work,"Apply")==false and app.action==nil)
    activate(work,"Review coordinates"); assert(work.rows[1].name:find("Clinic",1,true) and work.rows[1].name:find("Stop target",1,true))
    work.pick(work.rows[1]); assert(field(work,"z").value==nil,"an unknown saved floor must stay blank until explicitly chosen")
    activate(work,"Use these coordinates",{x=150,y=40,z=0})
    assert(app.action.point.x==150 and app.action.point.y==40 and app.action.point.z==0 and current.stops[1].target.x==100 and saved.stops[1].target.z==nil)
    assert(work.dialog.description:find("unsaved planning edits",1,true))
    activate(work,"Check feasibility"); assert(app.action.type=="calculate" and app.action.previewId=="coordinate-2")
    work:editStop(saved.stops[1],1,{previewId="coordinate-1"}); assert(work.status:find("preview changed",1,true),"an editor cannot silently switch to a newer candidate")
end)

test("road-coordinate resolution picks an actual interval while retaining saved direction and identity",function()
    local saved=reviewPlan("old-map")
    saved.roads={{id="must-keep",mode="must",direction="reverse",fromStopId="origin",toStopId="target",anchor={entry={x=0,y=0,z=0,mapId="old-map"},exit={x=100,y=0,z=0,mapId="old-map"},geometry={{x=0,y=0,z=0,mapId="old-map"},{x=100,y=0,z=0,mapId="old-map"}},mapSignature="old-map",z=0}}}
    local source={id="active-road",label="Current street",explored=true,geometry={{x=0,y=0,z=0},{x=200,y=0,z=0}},anchor={sourceId="native",mapSignature="current",nativeRoadId="Nav17",contextSignature="native-context"}}
    local preview={id="road-review",kind="load",status="needs_review",plan=saved,coordinateIssues={{kind="roadAnchor",roadId="must-keep"}}}
    local view={preview=preview,map={roads={source}},diagnostics={scope={maps="current"}}}; local work,app=workspace(view)
    work.browser=function(self,_,rows,pick) self.rows=rows; self.pick=pick end
    work:reviewCoordinates(preview); work.pick(work.rows[1]); work.pick(work.rows[1])
    assert(field(work,"mode")==nil and field(work,"direction")==nil and field(work,"leg")==nil,"anchor review cannot quietly change saved traversal semantics")
    assert(work.dialog.description:find("must | reverse | origin > target",1,true))
    activate(work,"Use current road interval",{entry=20,exit=40})
    local action=app.action
    assert(action.type=="resolvePreviewCoordinate" and action.previewId=="road-review" and action.issueIndex==1)
    assert(action.anchor.entry.x==20 and action.anchor.exit.x==40 and action.anchor.entry.z==0 and action.anchor.entry.mapId=="current" and action.anchor.nativeRoadId=="Nav17")
    assert(saved.roads[1].id=="must-keep" and saved.roads[1].direction=="reverse" and saved.roads[1].anchor.mapSignature=="old-map" and source.geometry[1].mapId==nil)
end)

test("candidate road replacement preserves user choices and a derived return-leg owner",function()
    local plan=reviewPlan("current"); plan.settings.returnToOrigin=true
    local choice={id="stable-road",mode="must",direction="forward",fromStopId="target",toStopId="return-origin",anchor={entry={x=20,y=0,z=0},exit={x=40,y=0,z=0},geometry={{x=20,y=0,z=0},{x=40,y=0,z=0}},mapSignature="current",z=0}}
    plan.roads={choice}
    local source={id="replacement",label="Replacement street",explored=true,geometry={{x=0,y=0,z=0},{x=200,y=0,z=0}},anchor={sourceId="native",mapSignature="current",contextSignature="replacement"}}
    local view={preview={id="replace-preview",kind="load",status="conflict",plan=plan},map={roads={source}},diagnostics={scope={maps="current"}}}
    local work,app=formWorkspace(view); work:editRoad(choice,nil,{previewId="replace-preview"})
    local sheet=work.sheet
    local leg=sheet.controls.leg; assert(leg.field.options[leg.control.selected].value=="leg-target>return-origin","a missing calculation cannot transfer a return-road choice to the first leg")
    sheet.controls.mode.control.selected=2; sheet.controls.direction.control.selected=3
    local replace; for _,child in ipairs(sheet.body.children) do if child.atlasTitle=="Choose replacement road" then replace=child end end
    assert(replace); replace:forceClick()
    local list=browserList(work.sheet); list:activate(list.rows[1],false,false)
    sheet=work.sheet; assert(sheet.controls.mode.field.options[sheet.controls.mode.control.selected].value=="prefer" and sheet.controls.direction.field.options[sheet.controls.direction.control.selected].value=="reverse")
    sheet.actionButtons[1]:forceClick()
    local edit=app.action.edit
    assert(app.action.previewId=="replace-preview" and edit.type=="updateRoad" and edit.roadId=="stable-road")
    assert(edit.changes.mode=="prefer" and edit.changes.direction=="reverse" and edit.changes.fromStopId=="target" and edit.changes.toStopId=="return-origin")
    assert(choice.mode=="must" and choice.direction=="forward" and choice.anchor.entry.x==20)
end)

test("explicit polygon review retags only a private geometry copy",function()
    local plan=reviewPlan("old-map"); local original={mapId="old-map",polygon={{x=0,y=0,mapId="old-map"},{x=10,y=0,mapId="old-map"},{x=10,y=10,mapId="old-map"}}}; plan.blocks={original}
    local preview={id="block-review",kind="load",status="needs_review",plan=plan,coordinateIssues={{kind="block",blockIndex=1}}}
    local work,app=workspace({preview=preview,diagnostics={scope={maps="current"}}}); work.browser=function(self,_,rows,pick) self.rows=rows; self.pick=pick end
    work:reviewCoordinates(preview); work.pick(work.rows[1]); activate(work,"Use current map coordinates")
    assert(app.action.type=="resolvePreviewCoordinate" and app.action.previewId=="block-review" and app.action.issueIndex==1 and app.action.block.mapId=="current")
    for _,point in ipairs(app.action.block.polygon) do assert(point.mapId=="current") end
    assert(original.mapId=="old-map" and original.polygon[1].mapId=="old-map" and original.z==nil)
end)

test("route review refreshes completed jobs without replacing another authoring sheet",function()
    local plan=reviewPlan("current"); local preview={id="route-live",kind="load",status="running",plan=plan}
    local view={revision=1,mode="Explore",preview=preview,results={rows={},total=0}}; local work=formWorkspace(view)
    work:previewActions(); local running=work.sheet; assert(running.actionButtons[1].enable==false)
    preview.status="ready"; preview.calculation={signature="calculation-1",feasible=true,legs={},distanceTiles=100}
    work:updateDialogs(view); assert(work.sheet~=running and work.sheet.actionButtons[1].enable==true)
    work:waypoint(nil,{x=10,y=20,z=0}); local authoring=work.sheet; authoring.controls.name.control:setText("Keep this new draft")
    preview.calculation.signature="calculation-2"; work:updateDialogs(view); assert(work.sheet==authoring and authoring.controls.name.control:getText()=="Keep this new draft")
    work:closeSheet(); work:sync(); assert(work.inspectButton.title=="Review preview","a first route preview stays discoverable outside Plan mode")
    work.inspectButton.onclick(); assert(work.sheet.actionButtons[1].enable==true)
end)

test("changed-trip review displays intent matches and leaves Resume as a separate action",function()
    local plan=reviewPlan("current"); plan.id="trip-plan"; plan.revision=2
    local execution={planId=plan.id,planRevision=1,scopeId="world",status="paused",reached={}}
    local summary={preservedStops={"target","other"},resetStops={"changed"},preservedRoads={"r1"},resetRoads={"r2","r3"},archivedObjectives=2,missingIntent=true}
    local view={plan=plan,execution=execution,diagnostics={scope={id="world",maps="current"}}}; local work,app=formWorkspace(view)
    app.dispatch=function(self,action)
        self.action=action
        if action.type=="reviewResume" then view.preview={id="resume-review",kind="resume",status="ready",plan=plan,reconciliation=summary,calculation={feasible=true,signature="resume-feasible"}}
        elseif action.type=="applyPreview" then execution.planRevision=2; execution.status="paused"; view.preview=nil end
        return true
    end
    work:startTrip(); local review
    for _,child in ipairs(work.sheet.body.children) do if child.atlasTitle=="Review changed trip" then review=child end end
    assert(review); review:forceClick(); assert(app.action.type=="reviewResume" and execution.planRevision==1 and execution.status=="paused")
    local text=sheetText(work.sheet)
    for _,expected in ipairs({"Unchanged stop intent 2","Changed stop intent 1","Unchanged road intent 1","Changed road intent 2","Archived objective completions 2","Prior intent metadata is missing"}) do assert(text:find(expected,1,true),"resume review omits "..expected) end
    work.sheet.actionButtons[1]:forceClick(); assert(app.action.type=="applyPreview" and execution.status=="paused")
    work:startTrip(); work.sheet.actionButtons[2]:forceClick(); assert(app.action.type=="startTrip" and app.action.mode=="resume")
end)

test("restored dirty drafts still require Save Discard or Cancel before library replacement",function()
    local current=reviewPlan("current"); current.dirty=true; current.name="Recovered changes"
    local work,app=workspace({plan=current}); work:libraryActions({id="saved",name="Named original",settings={}})
    activate(work,"Load preview")
    assert(work.dialog.title=="Unsaved route changes" and app.action==nil)
    local names={}; for _,action in ipairs(work.dialog.actions) do names[action.label]=true end
    assert(names["Save and continue"] and names["Discard and continue"] and names.Cancel)
    activate(work,"Cancel"); assert(app.action==nil and current.dirty)
end)

test("a real plan import reviews current coordinates and preserves the old trip until route Apply",function()
    local app=uiAppFixture(); local Json=require "KnoxAtlas/Json"
    app:attachMap({width=100,height=100})
    assert(app:dispatch({type="createPlan",targets={{label="Original stop",point={x=20,y=0,z=0,mapId="ui-map"}}},origin={mode="current"}}))
    for _=1,10000 do app:tick(); if app:view().plan.calculation and app:view().plan.calculation.feasible then break end end
    assert(app:view().plan.calculation and app:view().plan.calculation.feasible)
    assert(app:dispatch({type="savePlan",name="Original named route"}))
    assert(app:dispatch({type="startTrip",mode="new"}))
    for _=1,10000 do app:tick(); if app:view().execution and app:view().execution.status=="active" then break end end
    assert(app:dispatch({type="pauseTrip"}))
    local oldPlanId,oldTripId=app:view().plan.id,app:view().execution.id
    local imported=reviewPlan("foreign-map"); local text=assert(Json.encode({schema=1,kind="plan",plan=imported}))
    local work=formWorkspace(app:view()); work.app=app
    work:importData(); work.sheet.controls.text.control:setText(text); work.sheet.actionButtons[1]:forceClick()
    assert(app:view().importPreview and app:view().importPreview.status=="ready")
    work.sheet.actionButtons[1]:forceClick()
    assert(app:view().preview.kind=="load" and app:view().preview.status=="needs_review" and app:view().importPreview==nil)
    assert(app:view().plan.id==oldPlanId and app:view().execution.id==oldTripId)
    work.sheet.actionButtons[2]:forceClick(); local list=browserList(work.sheet); list:activate(list.rows[1],false,false)
    work.sheet.controls.x.control:setText("150"); work.sheet.controls.y.control:setText("0"); work.sheet.controls.z.control:setText("0")
    work.sheet.actionButtons[1]:forceClick()
    for _=1,10000 do
        app:tick(); work:updateDialogs(app:view())
        if app:view().preview.status=="ready" or app:view().preview.status=="conflict" then break end
    end
    assert(app:view().preview.status=="ready" and app:view().preview.calculation.distanceTiles==150)
    assert(app:view().plan.id==oldPlanId and app:view().execution.id==oldTripId and app:view().execution.status=="paused","review cannot replace the original draft or execution")
    work.sheet.actionButtons[1]:forceClick()
    assert(app:view().plan.id~=oldPlanId and app:view().plan.stops[1].target.x==150 and app:view().plan.dirty==true)
    assert(app:view().execution==nil and app:view().library[1].id==oldPlanId and app:view().library[1].stops[1].target.x==20)
    app:shutdown()
end)

test("coordinate-review road handles retain their staged preview context",function()
    local plan=reviewPlan("old-map"); local saved={id="saved-road",mode="must",direction="reverse",fromStopId="origin",toStopId="target"}
    local source={id="active",explored=true,geometry={{x=0,y=0,z=0},{x=200,y=0,z=0}},anchor={sourceId="native",mapSignature="current",contextSignature="active"}}
    local view={preview={id="handle-preview",kind="load",status="needs_review",plan=plan},map={roads={source}},diagnostics={scope={maps="current"}}}
    local work,app,detach=exportWorkspace(view); local map=work.map; local mx,my=60,0
    map.mapAPI={worldToUIX=function(_,x) return x end,worldToUIY=function(_,_,y) return y end,uiToWorldX=function(_,x) return x end,uiToWorldY=function(_,_,y) return y end}
    map.getMouseX=function() return mx end; map.getMouseY=function() return my end
    work:editRoad(source,nil,{previewId="handle-preview",resolveIndex=1,savedRoad=saved})
    map:onMouseDown(60,0); mx=30; map:onMouseMove(-30,0); map:onMouseUp(30,0)
    assert(field(work,"entry").value==30 and field(work,"exit").value==140 and field(work,"direction")==nil and app.action==nil)
    activate(work,"Use current road interval")
    assert(app.action.type=="resolvePreviewCoordinate" and app.action.previewId=="handle-preview" and app.action.issueIndex==1 and app.action.anchor.entry.x==30)
    detach()
end)

test("a valid saved endpoint-only anchor can change mode without fabricated geometry",function()
    local plan=reviewPlan("current")
    local choice={id="endpoint-only",mode="must",direction="forward",fromStopId="origin",toStopId="target",anchor={mapSignature="current",z=0,entry={x=20,y=0,z=0,mapId="current"},exit={x=40,y=0,z=0,mapId="current"}}}
    plan.roads={choice}
    local work,app=workspace({preview={id="endpoint-review",kind="load",status="conflict",plan=plan},map={roads={}}})
    work:editRoad(choice,nil,{previewId="endpoint-review"})
    assert(field(work,"entry").readOnly and field(work,"exit").readOnly and work.roadEdit==nil)
    activate(work,"Preview choice",{mode="prefer",direction="reverse"})
    assert(app.action.previewId=="endpoint-review" and app.action.edit.roadId=="endpoint-only")
    assert(app.action.edit.changes.mode=="prefer" and app.action.edit.changes.anchor.geometry==nil and app.action.edit.changes.anchor.entry.x==20 and app.action.edit.changes.anchor.exit.x==40)
    assert(choice.mode=="must" and choice.anchor.geometry==nil)
end)

test("backend materialized pages are rendered once with snapshot-wide counts",function()
    local rows={{id="result:3",name="Third"},{id="result:4",name="Fourth"}}
    local view={mode="Explore",results={text="all",rows=rows,total=5,page=2,pageSize=2,pageCount=3,pagePending=false,facets={kind={values={place=5}}}},selection={entityIds={"result:1"},count=1}}
    local work=renderableWorkspace(view); work.search=ISTextEntryBox:new(view.results.text,0,0,200,28); work:sync()
    assert(#work.list.rows==2 and work.list.rows[1].id=="result:3" and work.page==2,"a materialized second page cannot be sliced a second time")
    assert(work.resultCount.tooltip:find("5 results | 2/3",1,true) and work.pagePrev.enable and work.pageNext.enable)
    work:changePage(1); assert(work.app.action.type=="queryPage" and work.app.action.page==3 and view.results.total==5 and view.selection.count==1)
    view.results.page=3; view.results.rows={{id="result:5",name="Fifth"}}; work:sync()
    assert(#work.list.rows==1 and work.list.rows[1].id=="result:5" and not work.pageNext.enable)
    work:selectResultPage(); assert(work.app.action.type=="selectPage" and #work.app.action.ids==1 and work.app.action.ids[1]=="result:5" and work.app.action.page==3)
    assert(view.results.facets.kind.values.place==5 and view.selection.entityIds[1]=="result:1")
end)

test("pending identity pages disable every stale row action without changing selection",function()
    local row={id="old:row",name="Old page row"}
    local view={mode="Explore",results={text="all",rows={row},total=5,page=2,pageSize=2,pageCount=3,pagePending=true},selection={entityIds={"kept"},count=1}}
    local work=renderableWorkspace(view); work.search=ISTextEntryBox:new(view.results.text,0,0,200,28); work:sync(); assert(#work.list.rows==0 and work.pageSelect.enable==false and work.resultCount.tooltip:find("Loading results page",1,true))
    local routes=0; work.createRoute=function() routes=routes+1 end
    local list=classes.KnoxAtlasVirtualList:new(0,0,300,200,work,"results")
    list:activate(row,false,false); list:activate(row,false,true); list:activate(row,true,false)
    assert(work.app.action==nil and routes==0 and view.selection.entityIds[1]=="kept")
    assert(work:selectResultPage()==false and work.app.action==nil)
    work:changePage(1); assert(work.app.action.type=="queryPage" and work.app.action.page==3,"a newer page request may supersede the pending page")
end)

test("Memory pages use backend totals while legacy results retain local navigation",function()
    local pageRows={{id="memory:5",name="Fifth memory"},{id="memory:6",name="Sixth memory"}}
    local view={mode="Memory",results={text="memory",rows=pageRows,total=19,page=3,pageSize=2,pageCount=10},memory={rows=pageRows}}
    local work=renderableWorkspace(view); work.search=ISTextEntryBox:new(view.results.text,0,0,200,28); work:sync()
    assert(work.list.kind=="memory" and #work.list.rows==2 and work.resultCount.tooltip:find("19 memory records | 3/10",1,true))
    work:changePage(-1); assert(work.app.action.type=="queryPage" and work.app.action.page==2)
    local legacy={mode="Explore",settings={values=Settings.defaults()},results={text="legacy",rows={{id="1"},{id="2"},{id="3"},{id="4"},{id="5"}},total=5}}
    legacy.settings.values["search.pageSize"]=2
    work=renderableWorkspace(legacy); work.search=ISTextEntryBox:new(legacy.results.text,0,0,200,28); work:sync(); work:changePage(1); work:sync()
    assert(work.app.action==nil and work.page==2 and work.list.rows[1].id=="3" and work.list.rows[2].id=="4")
end)

test("a standalone road review keeps numeric intervals and explains unavailable map handles",function()
    local plan=reviewPlan("current"); local saved={id="saved",mode="must",direction="forward",fromStopId="origin",toStopId="target"}
    local source={id="active",geometry={{x=0,y=0,z=0},{x=200,y=0,z=0}},anchor={mapSignature="current",contextSignature="active"}}
    local view={preview={id="numeric-review",kind="load",status="needs_review",plan=plan},diagnostics={scope={maps="current"}}}
    local work,app=formWorkspace(view); work.map=nil
    work:editRoad(source,nil,{previewId="numeric-review",resolveIndex=1,savedRoad=saved})
    local sheet=work.sheet; assert(sheet.actionButtons[2].enable==false and sheet.actionButtons[2].tooltip:find("Open the Atlas map",1,true))
    sheet.actionButtons[2]:forceClick(); assert(app.action==nil and work.sheet==sheet)
    sheet.controls.entry.control:setText("20"); sheet.controls.exit.control:setText("40"); sheet.actionButtons[1]:forceClick()
    assert(app.action.type=="resolvePreviewCoordinate" and app.action.anchor.entry.x==20 and app.action.anchor.exit.x==40)
end)

test("travel estimates keep driving steady motion dwell fuel and empirical limits distinct",function()
    local estimate={expectedSeconds=100,expectedFuel=2,fuelUnits="l",plannedDwellSeconds=30,includingDwellSeconds=130,
        steadyMotion={seconds=80,assumptions="Ignores future stops and hazards."},uncertainty={lower=90,upper=130,count=5,nominalCoverage=0.8,futureCoverage="unverified"},fuelUncertainty={lower=1.5,upper=2.5,count=5,nominalCoverage=0.8,futureCoverage="unverified"}}
    local work=workspace({travelEstimate=estimate,travel={fuelSource="native_supported_burn",fuelEvidence={verified=true}}})
    work:showTravelEstimate(); local text=work.dialog.description
    for _,expected in ipairs({"Expected driving active-wall seconds 100.0","Steady-motion active-wall seconds 80.0","Planned dwell seconds 30.0","Including planned dwell seconds 130.0","Expected fuel 2.0 l","90.0 to 130.0","1.5 to 2.5","Held-out observations 5","Future coverage unverified","Ignores future stops and hazards"}) do assert(text:find(expected,1,true),"travel details omit "..expected) end
    assert(not text:find("80%",1,true),"nominal empirical coverage cannot become a future probability claim")
    work.app:view().travelEstimate={status="unknown",uncertaintyReason="route_unavailable"}; work:showTravelEstimate()
    assert(work.dialog.description:find("Expected driving active-wall seconds Unavailable",1,true) and work.dialog.description:find("A feasible route is required",1,true))
end)

test("remaining guidance does not reuse departure intervals as remaining uncertainty",function()
    local departure={expectedSeconds=100,expectedFuel=2,fuelUnits="l",plannedDwellSeconds=30,includingDwellSeconds=130,uncertainty={lower=90,upper=130,count=5}}
    local work=workspace({guidance={expectedDrivingSeconds=50,expectedFuel=1,steadyMotionSeconds=40,steadyMotionAssumptions="Chosen cruise only",plannedDwellSeconds=10,includingDwellSeconds=60,
        uncertaintyReason="Remaining-route intervals need comparable held-out forecasts.",departureEstimate=departure},execution={status="active"}})
    work:showNavigation(); local text=work.dialog.description; local split=assert(text:find("Departure estimate, not a remaining-route interval",1,true))
    local remaining=text:sub(1,split-1); local historical=text:sub(split)
    assert(remaining:find("Expected driving active-wall seconds 50.0",1,true) and remaining:find("Including planned dwell seconds 60.0",1,true))
    assert(remaining:find("Remaining-route intervals need comparable held-out forecasts",1,true) and not remaining:find("90.0 to 130.0",1,true))
    assert(historical:find("90.0 to 130.0",1,true) and historical:find("Future coverage unverified",1,true))
end)

test("proposal review records an explicit local note without altering route state",function()
    local proposal={id="review:1",kind="repeated_missed_turn",status="proposed",roadId="road:1",targetRoadId="road:2",point={x=10,y=20,z=0},observations=3,sessionCount=2,
        summary="Repeated missed turn",evidence={{encounterId="e1",source="validated_navigation"}}}
    local plan={id="unchanged"}; local route={{geometry={{x=0,y=0,z=0},{x=20,y=0,z=0}}}}
    local view={travelProposals={proposal},travelProposalStatus={limit=32,notRetained=4,acceptedNotesPreserved=true},plan=plan,map={route=route}}
    local work,app=workspace(view); work.browser=function(self,_,rows,pick,description) self.rows=rows; self.pick=pick; self.description=description end
    work:showTravelProposals()
    assert(work.description:find("Encounters not retained 4",1,true) and work.description:find("Accepted notes are preserved",1,true))
    assert(work.description:find("changes no graph truth, hard constraints, risk or plans",1,true))
    work.pick(work.rows[1]); activate(work,"Accept as local note")
    assert(app.action.type=="resolveTravelProposal" and app.action.id=="review:1" and app.action.decision=="accept")
    assert(view.plan==plan and view.map.route==route and proposal.status=="proposed","only App may record the review decision")
    work:showTravelProposals(); work.pick(work.rows[1]); activate(work,"Reject proposal")
    assert(app.action.decision=="reject" and view.plan==plan and view.map.route==route)
end)

test("reviewed source notes cannot be accepted or rejected again",function()
    local proposal={id="reviewed",kind="access",status="accepted_for_source_review",observations=3,sessionCount=1,summary="Accepted local note",evidence={}}
    local view={travelProposals={proposal}}; local work,app=formWorkspace(view)
    work:showTravelProposals(); local list=browserList(work.sheet); list:activate(list.rows[1],false,false)
    assert(work.sheet.actionButtons[1].enable==false and work.sheet.actionButtons[2].enable==false)
    work.sheet.actionButtons[1]:forceClick(); assert(app.action==nil and work.status=="This proposal has already been reviewed.")
    work.sheet.actionButtons[2]:forceClick(); assert(app.action==nil)
end)

test("compact guidance labels steady motion separately when modeled driving is unavailable",function()
    local work=workspace({guidance={steadyMotionSeconds=80,maneuver={kind="continue",distanceTiles=30}},settings={values=Settings.defaults()}})
    local panel=element(0,0,440,220); local text={}; panel.setStencilRect=function() end; panel.clearStencilRect=function() end; panel.drawText=function(_,value) text[#text+1]=value end
    local old=ISPanelJoypad.prerender; ISPanelJoypad.prerender=function() end; work:drawGuidance(panel); ISPanelJoypad.prerender=old
    local shown=table.concat(text," "); assert(shown:find("80 steady-motion seconds",1,true) and not shown:find("estimated driving seconds",1,true))
end)

test("real App pages retain all matches and select off-page identities through the UI",function()
    local app=uiAppFixture()
    assert(app:dispatch({type="setSetting",key="search.pageSize",value=20,scope="session"}))
    for index=1,25 do assert(app:dispatch({type="addWaypoint",name="Paged waypoint "..index,point={x=index,y=0,z=0,mapId="ui-map"}})) end
    for _=1,10000 do app:tick(); if #app:view().diagnostics.jobs.queued==0 then break end end
    assert(app:dispatch({type="query",text="kind IN (waypoint)"}))
    for _=1,10000 do app:tick(); local result=app:view().results; if not result.pending and not result.pagePending and result.total==25 then break end end
    local result=app:view().results
    assert(result.total==25 and result.page==1 and result.pageCount==2 and #result.rows==20)
    local first={}; for _,row in ipairs(result.rows) do first[row.id]=true end
    local work=renderableWorkspace(app:view()); work.app=app; work.search=ISTextEntryBox:new(app:view().results.text,0,0,200,28); work:sync()
    work:changePage(1)
    for _=1,10000 do app:tick(); if not app:view().results.pagePending and app:view().results.page==2 then break end end
    work:sync(); result=app:view().results
    assert(result.total==25 and #work.list.rows==5 and result.pageCount==2)
    for _,row in ipairs(work.list.rows) do assert(not first[row.id],"page materialization cannot duplicate the first page") end
    assert(work:send({type="selectAll"}))
    for _=1,10000 do app:tick(); if app:view().selection.count==25 then break end end
    assert(app:view().selection.count==25 and app:view().results.page==2 and #app:view().results.rows==5,"selection="..tostring(app:view().selection.count).." page="..tostring(app:view().results.page).." rows="..tostring(#app:view().results.rows).." pending="..tostring(app:view().results.pagePending))
    app:shutdown()
end)

test("actual route estimate distinguishes steady speed from unavailable learned driving time",function()
    local app=uiAppFixture()
    app:attachMap({width=100,height=100})
    assert(app:dispatch({type="createPlan",targets={{label="Timed stop",point={x=100,y=0,z=0,mapId="ui-map"}}},origin={mode="current"}}))
    for _=1,10000 do app:tick(); if app:view().plan.calculation and app:view().plan.calculation.feasible then break end end
    assert(app:dispatch({type="editPlan",edit={type="updateStop",stopId=app:view().plan.stops[1].id,changes={durationSeconds=30}}}))
    for _=1,10000 do app:tick(); if app:view().plan.calculation and app:view().plan.calculation.planRevision==app:view().plan.revision then break end end
    local estimate=app.travel:calculationEstimate(app:view().plan.calculation,{chosenCruiseTilesPerSecond=5,sessionMs=app:view().clock.sessionMs},{scopeId="ui-import",mapSignature="ui-map",rulesSignature="ui-rules"})
    assert(estimate and estimate.expectedSeconds==nil and estimate.steadyMotion.seconds==20 and estimate.plannedDwellSeconds==30 and estimate.includingDwellSeconds==nil,require("KnoxAtlas/Json").encode(estimate))
    local work=workspace({travelEstimate=estimate}); work:showTravelEstimate()
    assert(work.dialog.description:find("Expected driving active-wall seconds Unavailable",1,true) and work.dialog.description:find("Steady-motion active-wall seconds 20.0",1,true))
    assert(work.dialog.description:find("Planned dwell seconds 30.0",1,true) and work.dialog.description:find("Including planned dwell seconds Unavailable",1,true))
    app:shutdown()
end)

local function settleUIApp(app)
    for _=1,10000 do
        app:tick()
        if #app.scheduler:status().queued==0 and not app.searchPending then return app:view() end
    end
    error("The public UI fixture did not settle")
end

test("a real infeasible Resume exposes the current calculation in the navigation form",function()
    local app=uiAppFixture({settings={["route.objective"]="shortest"}})
    app:attachMap({width=100,height=100}); settleUIApp(app)
    assert(app:dispatch({type="createPlan",targets={{label="Pending stop",point={x=80,y=0,z=0,mapId="ui-map"}}},origin={mode="current"}})); settleUIApp(app)
    assert(app:view().plan.calculation.feasible)
    assert(app:dispatch({type="startTrip",mode="new"})); settleUIApp(app)
    assert(app:dispatch({type="pauseTrip"}))
    local telemetry=app.bridge.telemetry
    app.bridge.telemetry=function(self) local value=telemetry(self);value.position={x=500,y=500,z=0,mapId="ui-map"};return value end
    assert(app:dispatch({type="resumeTrip"})); settleUIApp(app)
    local view=app:view(); local calculation=view.plan.calculation
    assert(calculation.feasible==false and calculation.conflicts[1].code=="off_network_origin" and view.execution.status=="paused")
    local work=formWorkspace(view); work.app=app; work:showNavigation()
    local shown=sheetText(work.sheet)
    assert(shown:find("No road coverage within the configured approach distance",1,true),"Resume must explain why its current position cannot reach the road graph")
    for _,resolution in ipairs(calculation.conflicts[1].resolutions) do assert(shown:find(resolution,1,true),"navigation must retain each supplied resolution") end
    assert(view.execution.status=="paused" and view.plan.calculation==calculation and not view.preview,"opening navigation must only explain the current route")
    app:shutdown()
end)

test("navigation wraps every current conflict and localized resolution without changing actions",function()
    local message=string.rep("The required road remains excluded by the chosen restriction. ",12)
    local resolution="Choose another road."
    local localized="Eine andere Strasse mit unveraenderten Beschraenkungen auswaehlen."
    local originalText=getTextOrNull
    getTextOrNull=function(key)
        if key=="UI_KnoxAtlas_Resolution" then return "Loesung" end
        if key=="UI_KnoxAtlas_Choose_another_road_" then return localized end
        return originalText(key)
    end
    local conflicts={{message=message,code="required_road_conflict",resolutions={resolution}},{code="coverage_unknown"},"The destination needs review."}
    local view={plan={calculation={feasible=false,conflicts=conflicts}},execution={status="paused",currentStopId="pending"},
        guidance={warning="Guidance paused. Resume after reviewing the route."},preview={conflicts={{message="Unapplied preview only."}}}}
    local work=formWorkspace(view)
    for index,kind in ipairs({"resumeTrip","skipStop","completeObjective"}) do
        work.app.action=nil; work:showNavigation()
        local sheet=work.sheet; local shown=sheetText(sheet)
        assert(shown:find(message:sub(1,-2),1,true) and shown:find("coverage_unknown",1,true) and shown:find("The destination needs review.",1,true))
        assert(shown:find("Loesung | "..localized,1,true) and not shown:find("Unapplied preview only.",1,true),"current conflicts must stay separate from an unapplied preview")
        assert(sheet.body:getScrollHeight()>sheet.body.height and sheet.controls.orientation and sheet.controls.follow,"long explanations must use the existing scroll body and retain the view controls")
        for _,child in ipairs(sheet.body.children) do
            if child.name then assert(getTextManager():MeasureStringX(UIFont.Small,child.name)<=sheet.body.width-38,"every conflict line must fit the form body") end
        end
        assert(work.app.action==nil and view.plan.calculation.conflicts==conflicts and conflicts[1].message==message,"reading conflict details cannot dispatch or mutate route state")
        assert(sheet.actionButtons[index+1].atlasTitle==({"Resume","Skip stop","Confirm objective"})[index])
        sheet.actionButtons[index+1]:forceClick()
        assert(work.app.action.type==kind,"the existing navigation actions must keep their commands")
        assert(work.app.action.stopId==(index~=1 and "pending" or nil),"the existing navigation actions must keep their stop identity")
    end
    getTextOrNull=originalText
end)

test("navigation tolerates absent calculations and displays conflicts with unknown feasibility",function()
    for _,view in ipairs({{}, {plan={}}, {plan={calculation={feasible=true,conflicts={}}}}, {plan={calculation={feasible=false}}},
        {plan={calculation={conflicts={{message="Coverage has not been established."}}}}}}) do
        local work=formWorkspace(view); work:showNavigation()
        local shown=sheetText(work.sheet)
        assert(work.sheet.actionButtons[2].atlasTitle=="Resume" and work.sheet.actionButtons[3].atlasTitle=="Skip stop" and work.sheet.actionButtons[4].atlasTitle=="Confirm objective")
        if view.plan and view.plan.calculation and view.plan.calculation.conflicts and #view.plan.calculation.conflicts>0 then
            assert(shown:find("Coverage has not been established.",1,true),"unknown feasibility cannot hide a supplied conflict")
        else assert(not shown:find("Resolution |",1,true),"an absent conflict cannot invent a resolution") end
        assert(work.app.action==nil)
    end
end)

local function bodyAction(work,title)
    for _,child in ipairs(work.sheet.body.children) do if child.atlasTitle==title then child:forceClick(); return end end
    error("Body action unavailable "..title)
end

test("public Nearby controls execute exact areas and retain them during main search edits",function()
    local app=uiAppFixture(); app:attachMap({width=100,height=100}); settleUIApp(app)
    for _,place in ipairs({{name="Near",x=10},{name="Far",x=80}}) do assert(app:dispatch({type="addWaypoint",name=place.name,point={x=place.x,y=0,z=0,mapId="ui-map"}})) end
    settleUIApp(app)
    local work=workspace(app:view()); work.app=app; work.search=ISTextEntryBox:new('ALL(name = Near, name = Far) WITHIN area',0,0,200,28)
    work:showFilters(); assert(field(work,"areaOrigin").value=="current" and field(work,"areaRadius").value==100)
    assert(activate(work,"Run expression",{scope="entity",areaFilter=true,areaRadius=20,text='name = Near'})); local nearby=settleUIApp(app)
    assert(nearby.results.total==1 and nearby.results.rows[1].name=="Near" and nearby.effectiveQueryScope.kind=="entity" and nearby.effectiveQueryScope.area.radius==20)
    work:showFilters()
    assert(activate(work,"Run expression",{scope="area",areaRadius=100,text='ALL(name = Near, name = Far) WITHIN area'})); local view=settleUIApp(app)
    assert(view.results.total==1 and view.effectiveQueryScope.area.center.x==0 and view.effectiveQueryScope.area.center.z==0 and view.effectiveQueryScope.area.center.mapId=="ui-map")
    work:showFilters(); assert(field(work,"areaOrigin").value=="fixed")
    assert(activate(work,"Run expression",{scope="area",areaRadius=20})); view=settleUIApp(app)
    assert(view.results.total==0 and view.effectiveQueryScope.area.radius==20)
    work.search:setText('ALL(name = Near) WITHIN area'); work:runSearch(); view=settleUIApp(app)
    assert(view.results.total==1 and view.effectiveQueryScope.kind=="area" and view.effectiveQueryScope.area.radius==20,"main typing must not discard the chosen Nearby area "..require("KnoxAtlas/Json").encode({total=view.results.total,scope=view.effectiveQueryScope}))
    work:showFilters(); local previous=app.queryScope
    assert(activate(work,"Run expression",{areaMap="foreign-map"})==false and app.queryScope==previous)
    assert(activate(work,"Run expression",{areaMap="ui-map",areaX=80,areaY=0,areaZ=0,areaRadius=0,text='ALL(name = Far) WITHIN area'}))
    view=settleUIApp(app); assert(view.results.total==1 and view.effectiveQueryScope.area.center.x==80 and view.effectiveQueryScope.area.radius==0)
    app:shutdown()
end)

test("public saved-search controls stage context changes cancel and explicitly review coordinates while preserving AST",function()
    local app=uiAppFixture(); app:attachMap({width=100,height=100}); settleUIApp(app)
    assert(app:dispatch({type="query",text='(name = Near OR name = Far) AND NOT kind = vehicle',scope={kind="entity",area={center={x=10,y=20,z=1,mapId="ui-map"},radius=35,id="authored-area",name="Supplies"}}})); settleUIApp(app)
    assert(app:dispatch({type="saveQuery",name="Nearby supplies"})); local saved=app.searches[1]; local expected=require("KnoxAtlas/Query").format(saved.ast)
    local work=workspace(app:view()); work.app=app; work.closeSheet=function(self) self.closed=true end
    work.browser=function(self,title,rows,pick) self.browserRows=rows; self.pick=pick end
    local function load()
        work:selectionActions(); work.pick({id="searches"}); work.pick(work.browserRows[1])
    end
    assert(app:dispatch({type="addWaypoint",name="Private churn",point={x=40,y=0,z=0,mapId="ui-map"}})); settleUIApp(app)
    load(); settleUIApp(app); assert(app.savedQueryPreview==nil and work.closed and require("KnoxAtlas/Query").format(app.queryAst)==expected)
    assert(app:dispatch({type="query",text='kind = recipe',scope={kind="entity"}})); settleUIApp(app)
    app.scope.rules="changed-rules"; load()
    assert(app.queryText=='kind = recipe' and app.savedQueryPreview and work.dialog.title=="Saved search review")
    assert(work.dialog.description:find("rules applicability changed",1,true) and work.dialog.description:find(expected,1,true))
    assert(activate(work,"Cancel")); assert(app.savedQueryPreview==nil and app.queryText=='kind = recipe')
    app.scope.maps="new-map"; app.scope.world="new-world"; load()
    assert(field(work,"areaMap").value=="new-map" and work.dialog.description:find("ui-map",1,true) and work.dialog.description:find("new-map",1,true))
    assert(app.queryText=='kind = recipe')
    app.scope.mods="changed-mods"; assert(activate(work,"Confirm and run")==false and app.savedQueryPreview and work.dialog.title=="Saved search review")
    assert(activate(work,"Confirm and run",{areaX=90,areaY=100,areaZ=2,areaRadius=45})); settleUIApp(app)
    assert(app.savedQueryPreview==nil and require("KnoxAtlas/Query").format(app.queryAst)==expected)
    assert(app.queryScope.area.center.x==90 and app.queryScope.area.center.y==100 and app.queryScope.area.center.z==2 and app.queryScope.area.center.mapId=="new-map" and app.queryScope.area.radius==45)
    assert(app.queryScope.kind=="entity" and app.queryScope.area.id=="authored-area" and app.queryScope.area.name=="Supplies")
    app.searches[#app.searches+1]={id="legacy-query",name="Legacy",text='kind = item',scope={kind="entity"}}
    assert(work:send({type="loadSavedQuery",id="legacy-query"})); work:reviewSavedQuery()
    assert(work.dialog.description:find("no applicability context",1,true)); assert(activate(work,"Cancel"))
    app:shutdown()
end)

local function publicSource(app,id)
    for _,source in ipairs(app:view().sources or {}) do if source.id==id then return source end end
    error("Public source unavailable "..id)
end

test("public source controls distinguish all selected and no regions and replace named field overrides",function()
    local app=uiAppFixture(); settleUIApp(app)
    local source={id="ui-source",name="UI source",enabled=true,accessStatus="approved",knownRegions={"north","south"},knownRegionsPartial=true,regionRestrictionReason="Unknown regions are excluded by restrictions.",regionIdentityReason="Use exact declared aliases.",
        regionsRestricted=true,effectiveAllowedRegions={"north"},fieldKeys={"definition","placement","labels","classifications"},fieldChoices={"fallback","supplementary","preferred"},
        effectiveFieldPrecedence={definition="fallback",placement="supplementary",labels="preferred",classifications="fallback"},fieldPolicyOrigins={definition="global",placement="source",labels="field",classifications="global"}}
    app.sources={source}; app:publish()
    assert(app:dispatch({type="setSource",sourceId=source.id,regions={"north"}}));source=publicSource(app,source.id)
    local work=formWorkspace(app:view()); work.app=app; work.width=400; work.height=360
    work:sourceRegions(source)
    local list; for _,child in ipairs(work.sheet.body.children) do if child.kind=="facet" then list=child end end
    assert(list and list.rows[1].checked and not list.rows[2].checked)
    local explanation=""; local lastLabel=0
    for _,child in ipairs(work.sheet.body.children) do if child.name then explanation=explanation..child.name.." "; lastLabel=math.max(lastLabel,child.y+child.height) end end
    assert(explanation:find("discovery is partial",1,true) and explanation:find("unknown or conflicting",1,true) and work.sheet.search.y>=lastLabel)
    bodyAction(work,"No regions"); assert(publicSource(app,source.id).configuredPolicy.config.regions and #publicSource(app,source.id).configuredPolicy.config.regions==0)
    work:sourceRegions(publicSource(app,source.id)); bodyAction(work,"All regions"); assert(publicSource(app,source.id).configuredPolicy.config.regions==nil)
    work:sourceRegions(publicSource(app,source.id));for _,child in ipairs(work.sheet.body.children) do if child.kind=="facet" then list=child end end
    list.onActivate(list.rows[2]);bodyAction(work,"Use selected"); assert(#publicSource(app,source.id).configuredPolicy.config.regions==1 and publicSource(app,source.id).configuredPolicy.config.regions[1]=="north")
    assert(app:dispatch({type="setSource",sourceId=source.id,fieldPrecedence={labels="preferred"}}));source=publicSource(app,source.id)
    work=workspace(app:view());work.app=app;work:sourceFields(source)
    assert(field(work,"definition").value=="inherit" and field(work,"labels").value=="preferred" and work.dialog.description:find("below authoritative game facts",1,true))
    assert(activate(work,"Apply",{definition="preferred",placement="inherit",labels="inherit",classifications="supplementary"}))
    local selected=publicSource(app,source.id).configuredPolicy.config.fieldPrecedence
    assert(selected.definition=="preferred" and selected.classifications=="supplementary" and selected.labels==nil and selected.placement==nil)
    assert(activate(work,"Reset all fields"));assert(require("KnoxAtlas/Tables").any(publicSource(app,source.id).configuredPolicy.config.fieldPrecedence)==false)
    app:shutdown()
end)

test("accepted source choices reopen from the public configured policy before validation settles",function()
    local app=uiAppFixture();settleUIApp(app)
    local source={id="pending-ui-source",name="Pending source",enabled=true,status="loading",accessStatus="approved",knownRegions={"north","south"},
        fieldKeys={"definition","placement","labels","classifications"},fieldChoices={"fallback","supplementary","preferred"},
        effectiveFieldPrecedence={definition="fallback",placement="fallback",labels="fallback",classifications="fallback"},fieldPolicyOrigins={definition="source",placement="source",labels="source",classifications="source"}}
    app.sources={source};app:publish()
    local work=workspace(app:view());work.app=app;work:sourceFields(publicSource(app,source.id))
    assert(field(work,"definition").value=="inherit");assert(activate(work,"Apply",{definition="preferred"}))
    local pending=publicSource(app,source.id)
    assert(pending.policyPending==true and #app:view().diagnostics.jobs.queued>0 and pending.configuredPolicy.fieldModes.definition=="preferred" and pending.effectiveFieldPrecedence.definition=="fallback")
    work:sourceFields(pending)
    assert(field(work,"definition").value=="preferred" and work.dialog.description:find("Validation pending",1,true) and work.dialog.description:find("Configured preferred",1,true) and work.dialog.description:find("Last validated fallback",1,true))
    assert(activate(work,"Reset all fields"));pending=publicSource(app,source.id);work:sourceFields(pending)
    assert(field(work,"definition").value=="inherit" and pending.policyPending and pending.configuredPolicy.fieldOrigins.definition~="field")
    assert(app:dispatch({type="setSource",sourceId=source.id,regions={}}));pending=publicSource(app,source.id)
    work=formWorkspace(app:view());work.app=app;work.width=640;work.height=720;work:sourceRegions(pending)
    local list;for _,child in ipairs(work.sheet.body.children) do if child.kind=="facet" then list=child end end
    assert(list and not list.rows[1].checked and not list.rows[2].checked)
    bodyAction(work,"All regions");pending=publicSource(app,source.id);work:sourceRegions(pending)
    for _,child in ipairs(work.sheet.body.children) do if child.kind=="facet" then list=child end end
    assert(list.rows[1].checked and list.rows[2].checked and pending.configuredPolicy.config.regions==nil)
    assert(app:dispatch({type="setSource",sourceId=source.id,enabled=false,domains={},policy="combined",intervalHours=6}))
    work=workspace(app:view());work.app=app;work:editSource(publicSource(app,source.id))
    assert(field(work,"enabled").value==false and field(work,"domainMode").value=="none" and field(work,"policy").value=="combined" and field(work,"hours").value==6)
    assert(activate(work,"Apply"));assert(#publicSource(app,source.id).configuredPolicy.config.domains==0)
    app:shutdown()
end)

test("location preparation rejects route overflow before reading selected details",function()
    local view={selection={entityIds={"first","second"}},plan={stops={{id="existing"}}},settings={values=Settings.defaults()}}
    view.settings.values["route.maxStops"]=2
    local work,app=workspace(view)
    assert(work:prepareLocations("addToPlan")==false and app.action==nil and work.status:find("remaining route stop limit",1,true))
end)

test("prepared candidate controls preserve same-coordinate location identities and native approach metadata",function()
    local view={selection={entityIds={"item:Supplies"}}};local work,app=workspace(view)
    work.browser=function(self,title,rows,pick) self.browserRows=rows;self.pick=pick end
    assert(work:createRoute());assert(app.action.type=="prepareSelectionDetails" and #app.action.ids==1)
    local requestId=app.action.requestId
    view.selection.details={requestId=requestId,contextToken="candidate-context",status="ready",rows={{id="item:Supplies",name="Supplies",requiresLocationChoice=true,locationCandidates={
        {point={x=100,y=200,z=0,mapId="active"},locationId="room:first",possible=true,approachRequired=true,approachReason="Interior needs review"},
        {point={x=100,y=200,z=0,mapId="active"},locationId="room:second",possible=true,approachRequired=true,approach={x=98,y=200,z=0,mapId="active"},approachReason="Interior needs review"}}}}}
    work:selectionDetails(view)
    assert(#work.browserRows==2 and work.browserRows[1].name~=work.browserRows[2].name)
    assert(work.browserRows[2].subtitle:find("Approach needs review",1,true))
    work.pick(work.browserRows[2]);assert(work.dialog.title=="Create route")
    assert(activate(work,"Create plan"));local target=app.action.targets[1]
    assert(app.action.type=="createPlan" and app.action.selectionContextToken=="candidate-context" and target.id=="item:Supplies" and target.locationId=="room:second")
    assert(target.target.x==100 and target.target.y==200 and target.target.z==0 and target.approachRequired==true and target.approach==nil and target.approachReviewed==nil)
    assert(target.approachReason=="Interior needs review")
end)

test("show selection batches disclose exact identities and require explicit Continue",function()
    local ids={};for index=1,102 do ids[index]="located:"..index end
    local view={selection={entityIds=ids}};local work,app=workspace(view)
    assert(work:prepareLocations("showSelection"));assert(#app.action.ids==100 and app.action.ids[100]=="located:100")
    local requestId=app.action.requestId;local rows={};for index=1,100 do rows[index]={id=ids[index],point={x=index,y=0,z=0}} end
    view.selection.details={requestId=requestId,contextToken="batch-context",status="ready",rows=rows};work:selectionDetails(view)
    assert(work.dialog.description:find("1 - 100 / 102",1,true) and work.dialog.description:find("entity count is not a marker count",1,true))
    activate(work,"Show this batch");assert(app.action.type=="showSelection" and app.action.selectionContextToken=="batch-context" and #app.action.ids==100 and work.dialog.title=="Selection batch complete")
    activate(work,"Continue");assert(app.action.type=="prepareSelectionDetails" and #app.action.ids==2 and app.action.ids[1]=="located:101" and app.action.requestId~=requestId)
    view.selection.details={requestId=app.action.requestId,contextToken="batch-context",status="ready",rows={{id=ids[101],point={x=101,y=0,z=0}},{id=ids[102],point={x=102,y=0,z=0}}}};work:selectionDetails(view)
    activate(work,"Show this batch");assert(#app.action.ids==2 and work.dialog.description:find("101 - 102 / 102",1,true) and #view.selection.entityIds==100 and view.selection.entityIdsComplete==false)
end)

test("cancelled or invalidated preparation cannot open a stale route editor",function()
    local view={selection={entityIds={"located"}}};local work,app=workspace(view)
    assert(work:createRoute());local requestId=app.action.requestId
    activate(work,"Cancel");view.selection.details={requestId=requestId,status="ready",rows={{id="located",point={x=10,y=0,z=0}}}};work:selectionDetails(view)
    assert(work.selectionPreparation==nil and work.dialog.title=="Preparing selection locations" and app.action.type=="prepareSelectionDetails")
    assert(work:createRoute());view.selection.details={requestId=app.action.requestId,status="error",error="Source policy changed"};work:selectionDetails(view)
    assert(work.dialog.title=="Selection locations unavailable" and work.dialog.description=="Source policy changed")
    assert(work:createRoute());view.selection.details={requestId=app.action.requestId,status="ready",rows={}};work:selectionDetails(view)
    assert(work.dialog.title=="Selection locations unavailable" and app.action.type=="prepareSelectionDetails")
end)

test("immediately rejected preparation shows its error instead of a continuing loading dialog",function()
    local work,app=workspace({selection={entityIds={"located"}}})
    app.dispatch=function() return false,"Selection context expired" end
    assert(work:createRoute()==false and work.dialog.title=="Selection locations unavailable" and work.dialog.description=="Selection context expired" and work.selectionPreparation==nil)
end)

test("route preparation rejects a context change between bounded slices",function()
    local ids={};for index=1,101 do ids[index]="located:"..index end
    local view={selection={entityIds=ids},settings={values=Settings.defaults()}};view.settings.values["route.maxStops"]=150
    local work,app=workspace(view);assert(work:createRoute())
    local rows={};for index=1,100 do rows[index]={id=ids[index],point={x=index,y=0,z=0}} end
    view.selection.details={requestId=app.action.requestId,contextToken="first-context",status="ready",rows=rows};work:selectionDetails(view)
    assert(app.action.type=="prepareSelectionDetails" and #app.action.ids==1 and app.action.ids[1]==ids[101])
    view.selection.details={requestId=app.action.requestId,contextToken="changed-context",status="ready",rows={{id=ids[101],point={x=101,y=0,z=0}}}};work:selectionDetails(view)
    assert(work.dialog.title=="Selection locations unavailable" and work.dialog.description:find("source context changed",1,true) and app.action.type=="prepareSelectionDetails")
end)

test("native stop controls require explicit approach review and keep priority separate from manual order",function()
    local stop={id="visit",targetId="room:native",locationId="room:native",label="Interior",target={x=100,y=200,z=0,mapId="active"},approach={x=98,y=200,z=0,mapId="active"},approachRequired=true,approachReviewed=false,priority=0}
    local view={plan={id="route",revision=1,stops={stop}}};local work,app=workspace(view)
    work:editStop(stop,1)
    assert(field(work,"approachReview").value=="keep" and field(work,"priority").value==0 and work.dialog.description:find("cost may increase",1,true))
    activate(work,"Preview changes",{label="New label",priority=80})
    assert(app.action.edit.changes.target==nil and app.action.edit.changes.approach==nil and app.action.edit.changes.priority==80 and view.plan.stops[1]==stop)
    app.action=nil;assert(activate(work,"Preview changes",{ax=90,approachReview="keep"})==false and app.action==nil)
    assert(activate(work,"Preview changes",{approachReview="review"}));assert(app.action.edit.changes.approach.x==98 and app.action.edit.changes.approach.mapId=="active")
    assert(activate(work,"Preview changes",{approachReview="clear"}));assert(app.action.edit.clearApproach==true and app.action.edit.changes.clearApproach==nil and app.action.edit.changes.approach==nil)
    app.action=nil;assert(activate(work,"Preview changes",{priority=100.5})==false and app.action==nil)
    work=renderableWorkspace({mode="Plan",plan={stops={stop},calculation={conflicts={{code="approach_required",stopId="visit"}}}}});work:sync()
    assert(work.routeList.rows[1].subtitle:find("Approach needs review",1,true))
end)

test("an erased saved-query preview closes its visible review without leaving captured private text",function()
    local app=uiAppFixture();settleUIApp(app)
    app.searches={{id="legacy-private",name="Private search",text='name = Hidden',scope={kind="entity"}}}
    assert(app:dispatch({type="loadSavedQuery",id="legacy-private"}));assert(app:view().savedQueryPreview)
    local work=formWorkspace(app:view());work.app=app;work.width=640;work.height=720
    work:reviewSavedQuery();local sheet=work.sheet;assert(sheet and work.savedQueryReviewSheet==sheet)
    assert(app:dispatch({type="forgetProfile",confirm=true}));work:sync()
    assert(app:view().savedQueryPreview==nil and work.sheet==nil and work.savedQueryReviewSheet==nil and sheet.visible==false)
    settleUIApp(app);app:shutdown()
end)

test("actual App native stop controls review legacy approaches retain label-only review and clear through a conflict preview",function()
    local point={x=100,y=0,z=0,mapId="ui-map"}
    local app=uiAppFixture({records={{id="room:legacy",kind="room",name="Legacy interior",point=point,properties={approachRequired=true,approachReason="Review the interior approach."},claims={{id="legacy:placement",evidence="placement",applicability="matched",point=point}}}}})
    app:attachMap({width=100,height=100});settleUIApp(app)
    assert(app:dispatch({type="createPlan",targets={{id="room:legacy",point=point}},origin={mode="current"}}));settleUIApp(app)
    app.plan.stops[1].approach={x=98,y=0,z=0,mapId="ui-map"};app.plan.stops[1].approachReviewed=nil
    assert(app:dispatch({type="calculate"}));settleUIApp(app)
    local stop=app:view().plan.stops[1];assert(app:view().plan.calculation.feasible==false)
    local work=workspace(app:view());work.app=app
    work:editStop(stop,1);assert(activate(work,"Preview changes",{label="Label without review"}));settleUIApp(app)
    assert(app:view().preview.status=="conflict" and app:view().preview.plan.stops[1].approach.x==98 and app:view().preview.plan.stops[1].approachReviewed~=true)
    work:previewActions();assert(activate(work,"Cancel"));stop=app:view().plan.stops[1]
    work:editStop(stop,1);assert(activate(work,"Preview changes",{approachReview="review"}));settleUIApp(app)
    assert(app:view().preview.status=="ready" and app:view().preview.plan.stops[1].approachReviewed==true and app:view().plan.stops[1].approachReviewed~=true)
    work:previewActions();assert(activate(work,"Apply"));settleUIApp(app);stop=app:view().plan.stops[1]
    assert(stop.target.x==100 and stop.approach.x==98 and stop.approachReviewed==true)
    work:editStop(stop,1);assert(activate(work,"Preview changes",{label="Reviewed label"}));settleUIApp(app)
    assert(app:view().preview.status=="ready" and app:view().preview.plan.stops[1].approachReviewed==true)
    work:previewActions();assert(activate(work,"Apply"));settleUIApp(app);stop=app:view().plan.stops[1]
    work:editStop(stop,1);assert(activate(work,"Preview changes",{x=110}));settleUIApp(app)
    assert(app:view().preview.status=="conflict" and app:view().preview.plan.stops[1].target.x==110 and app:view().preview.plan.stops[1].approachReviewed~=true)
    assert(app:view().plan.stops[1].target.x==100 and app:view().plan.calculation.feasible==true)
    work:previewActions();assert(activate(work,"Cancel"));stop=app:view().plan.stops[1]
    work:editStop(stop,1);assert(activate(work,"Preview changes",{approachReview="clear"}));settleUIApp(app)
    assert(app:view().preview.status=="conflict" and app:view().preview.plan.stops[1].approach==nil and app:view().preview.plan.stops[1].approachReviewed~=true)
    assert(app:view().plan.stops[1].approach.x==98 and app:view().plan.calculation.feasible==true and app.execution==nil)
    work:previewActions();assert(activate(work,"Cancel"));assert(app:view().plan.stops[1].approachReviewed==true)
    app:shutdown()
end)

test("actual App off-page definition controls prepare bound candidates before show pin route and native approach review",function()
    local records,relations={},{}
    for index=1,25 do
        local id=string.format("item:Supply:%02d",index)
        records[#records+1]={id=id,kind="item",name="Supply "..index,claims={{id=id..":definition",evidence="definition",applicability="matched"}}}
        for _,locationId in ipairs({"room:ui-first","room:ui-second"}) do relations[#relations+1]={id=id..":"..locationId,from=id,to=locationId,kind="possible_source",claim={evidence="possible_source",applicability="matched"}} end
    end
    for _,id in ipairs({"room:ui-first","room:ui-second"}) do records[#records+1]={id=id,kind="room",name=id,point={x=100,y=0,z=0,mapId="ui-map"},
        properties={approachRequired=true,approachStatus="requires_review",requiresReview=true,approachReason="Native interior requires a reviewed approach."},
        claims={{id=id..":placement",sourceId="local_game",evidence="placement",applicability="matched",point={x=100,y=0,z=0,mapId="ui-map"}}}} end
    local app=uiAppFixture({records=records,relations=relations,settings={["search.pageSize"]=20}})
    app:attachMap({width=100,height=100});settleUIApp(app)
    assert(app:dispatch({type="query",text='kind = item'}));settleUIApp(app)
    assert(app:view().results.total==25 and #app:view().results.rows==20)
    assert(app:dispatch({type="selectAll"}));settleUIApp(app);assert(app:view().selection.count==25)
    local id="item:Supply:25";for _,row in ipairs(app:view().results.rows) do assert(row.id~=id,"the chosen definition must be off the materialized first page") end
    local work=workspace(app:view());work.app=app;work.closeSheet=function() end
    work.browser=function(self,title,rows,pick) self.browserRows=rows;self.pick=pick end
    assert(work:prepareLocations("showSelection",{id}));settleUIApp(app);work:selectionDetails(app:view())
    assert(work.dialog.title=="Prepared selection locations");activate(work,"Show this batch")
    assert(#app.shownIds==1 and app.shownIds[1]==id and app.execution==nil)
    assert(work:prepareLocations("pinSelection",{id}));settleUIApp(app);work:selectionDetails(app:view());activate(work,"Pin this batch")
    assert(#work.browserRows==2 and work.browserRows[1].candidate.locationId~=work.browserRows[2].candidate.locationId)
    local chosen;for _,row in ipairs(work.browserRows) do if row.candidate.locationId=="room:ui-second" then chosen=row end end;assert(chosen)
    work.pick(chosen);assert(app.annotations[id].locationId=="room:ui-second" and app.annotations[id].point.x==100 and app.execution==nil)
    assert(work:createRoute({id}));settleUIApp(app);work:selectionDetails(app:view())
    local selected;for _,row in ipairs(work.browserRows) do if row.candidate.locationId=="room:ui-second" then selected=row end end;assert(selected)
    work.pick(selected);assert(work.dialog.title=="Create route");assert(activate(work,"Create plan"));settleUIApp(app)
    local stop=app:view().plan.stops[1]
    assert(stop.targetId==id and stop.locationId=="room:ui-second" and stop.target.x==100 and stop.target.z==0 and stop.approachRequired==true and stop.approachReviewed~=true and stop.approach==nil)
    local conflict=false;for _,value in ipairs(app:view().plan.calculation.conflicts or {}) do conflict=conflict or value.code=="approach_required" and value.stopId==stop.id end;assert(conflict and app.execution==nil)
    work:editStop(stop,1);assert(activate(work,"Preview changes",{approachReview="review",ax=90,ay=0,az=0}));settleUIApp(app)
    assert(app:view().preview.status=="ready" and app:view().preview.plan.stops[1].approachReviewed==true and app:view().plan.stops[1].approachReviewed~=true)
    work:previewActions();assert(activate(work,"Apply"));settleUIApp(app)
    stop=app:view().plan.stops[1];assert(stop.locationId=="room:ui-second" and stop.target.x==100 and stop.approach.x==90 and stop.approachReviewed==true and app.execution==nil)
    work:editStop(stop,1);assert(activate(work,"Preview changes",{label="Reviewed interior label"}));settleUIApp(app)
    assert(app:view().preview.status=="ready" and app:view().preview.plan.stops[1].approachReviewed==true and app:view().preview.plan.stops[1].approach.x==90)
    work:previewActions();assert(activate(work,"Apply"));settleUIApp(app);stop=app:view().plan.stops[1]
    work:editStop(stop,1);assert(activate(work,"Preview changes",{approachReview="clear"}));settleUIApp(app)
    assert(app:view().preview.status=="conflict" and app:view().preview.plan.stops[1].approach==nil and app:view().preview.plan.stops[1].approachReviewed~=true)
    assert(app:view().plan.stops[1].approach.x==90 and app:view().plan.calculation.feasible==true and app.execution==nil)
    work:previewActions();assert(activate(work,"Cancel"));assert(app:view().plan.stops[1].approachReviewed==true)
    app:shutdown()
end)

test("actual priority editor keeps manual order until an explicit Optimize preview is applied",function()
    local app=uiAppFixture();app:attachMap({width=100,height=100});settleUIApp(app)
    assert(app:dispatch({type="createPlan",targets={{id="near",label="Near",point={x=10,y=0,z=0,mapId="ui-map"}},{id="far",label="Far",point={x=80,y=0,z=0,mapId="ui-map"}}},origin={mode="current"}}));settleUIApp(app)
    local original=app:view().plan;assert(original.calculation.distanceTiles==80)
    local nearId,farId=original.stops[1].id,original.stops[2].id
    local work=workspace(app:view());work.app=app
    work:editStop(original.stops[2],2);assert(activate(work,"Preview changes",{priority=100}));settleUIApp(app)
    assert(app:view().plan.stops[1].id==nearId and app:view().preview.plan.stops[1].id==nearId and app:view().preview.plan.stops[2].priority==100)
    work:previewActions();assert(activate(work,"Apply"));settleUIApp(app)
    assert(app:view().plan.stops[1].id==nearId and app:view().plan.calculation.distanceTiles==80)
    assert(work:send({type="optimize"}));settleUIApp(app)
    assert(app:view().plan.stops[1].id==nearId and app:view().preview.plan.stops[1].id==farId and app:view().preview.calculation.distanceTiles==150 and app:view().preview.calculation.priorityScore==100)
    work:previewActions();assert(work.dialog.description:find("Weighted stop position 100",1,true) and work.dialog.description:find("route cost",1,true))
    assert(activate(work,"Cancel"));assert(app:view().plan.stops[1].id==nearId and app.execution==nil)
    assert(work:send({type="optimize"}));settleUIApp(app);work:previewActions();assert(activate(work,"Apply"));settleUIApp(app)
    assert(app:view().plan.stops[1].id==farId and app:view().plan.calculation.distanceTiles==150 and app.execution==nil)
    assert(work:send({type="undo"}));settleUIApp(app);assert(app:view().plan.stops[1].id==nearId and app:view().plan.stops[2].priority==100)
    app:shutdown()
end)

test("map inspector actions use trusted locations outside the current query without selecting them",function()
    local room={id="room:outside-filter",kind="room",name="Outside room",point={x=80,y=0,z=0,mapId="ui-map"},properties={approachRequired=true},
        claims={{id="outside-room:placement",evidence="placement",applicability="matched",point={x=80,y=0,z=0,mapId="ui-map"}}}}
    local app=uiAppFixture({records={room}});app:attachMap({width=100,height=100});settleUIApp(app)
    assert(app:dispatch({type="addWaypoint",name="Persistent camp",point={x=50,y=0,z=0,mapId="ui-map"},visible=true}));settleUIApp(app)
    local id=app:view().waypoints[1].id
    assert(app:dispatch({type="query",text='kind = item'}));settleUIApp(app)
    assert(app:view().results.total==0 and app:view().selection.count==0)
    assert(app:dispatch({type="inspect",id=id}));settleUIApp(app)
    local work=workspace(app:view());work.app=app;work.browser=function(self,title,rows,pick) self.pick=pick end
    local function choose(action)
        work:inspectorActions();work.pick({id=action});settleUIApp(app);work:selectionDetails(app:view())
    end
    choose("route");assert(work.dialog.title=="Create route");activate(work,"Cancel")
    choose("show");assert(work.dialog.title=="Prepared selection locations");activate(work,"Show this batch");assert(work.dialog.title=="Selection batch complete")
    choose("waypoint");assert(work.dialog.title=="Add waypoint" and field(work,"x").value==50 and field(work,"z").value==0);activate(work,"Cancel")
    assert(app:view().selection.count==0 and app.queryText=='kind = item' and app:view().plan==nil and app.execution==nil)
    assert(app:dispatch({type="inspect",id=room.id}));choose("route");assert(work.dialog.title=="Create route");assert(activate(work,"Create plan"));settleUIApp(app)
    local stop=app:view().plan.stops[1]
    assert(stop.targetId==room.id and stop.target.x==80 and stop.approachRequired==true and stop.approachReviewed~=true and not app:view().plan.calculation.feasible)
    assert(app:view().selection.count==0 and app.queryText=='kind = item' and app.execution==nil)
    app:shutdown()
end)

test("inspector location tokens reject replacement source map world and forged identities",function()
    local app=uiAppFixture({records={{id="item:unlocated",kind="item",name="Unlocated",claims={{id="unlocated:definition",evidence="definition",applicability="matched"}}}}})
    app:attachMap({width=100,height=100});settleUIApp(app)
    for _,entry in ipairs({{name="First",x=50},{name="Second",x=80}}) do assert(app:dispatch({type="addWaypoint",name=entry.name,point={x=entry.x,y=0,z=0,mapId="ui-map"}})) end;settleUIApp(app)
    local first,second=app:view().waypoints[1].id,app:view().waypoints[2].id
    assert(app:dispatch({type="query",text='name = Nobody'}));settleUIApp(app)
    local function prepared(id,request)
        assert(app:dispatch({type="inspect",id=id}));settleUIApp(app)
        assert(app:dispatch({type="prepareSelectionDetails",ids={id},requestId=request}));settleUIApp(app)
        local details=app:view().selection.details;assert(details.status=="ready" and details.rows[1].id==id);return details.contextToken
    end
    local token=prepared(first,"inspector-first")
    assert(app:dispatch({type="inspect",id=second}));settleUIApp(app)
    assert(app:dispatch({type="showSelection",ids={first},selectionContextToken=token})==false)
    assert(app:view().selection.details.status=="error" and app:view().selection.details.requestId=="inspector-first")
    assert(app:dispatch({type="prepareSelectionDetails",ids={first},requestId="not-current"})==false)
    token=prepared(second,"inspector-second")
    assert(app:dispatch({type="createPlan",targets={{id=second,point={x=80,y=0,z=0,mapId="ui-map"},locationId="room:forged"}},selectionContextToken=token})==false and app:view().plan==nil)
    local originalMap=app.scope.maps;app.scope.maps="changed-map"
    assert(app:dispatch({type="showSelection",ids={second},selectionContextToken=token})==false);app.scope.maps=originalMap
    token=prepared(second,"inspector-world");local originalScope=app.scope.id;app.scope.id="changed-world"
    assert(app:dispatch({type="showSelection",ids={second},selectionContextToken=token})==false);app.scope.id=originalScope
    token=prepared(second,"inspector-policy")
    assert(app:dispatch({type="setSetting",key="providers.precedence",scope="global",value="supplementary"}));settleUIApp(app)
    assert(app:dispatch({type="showSelection",ids={second},selectionContextToken=token})==false)
    assert(app:dispatch({type="inspect",id="item:unlocated"}));settleUIApp(app)
    assert(app:dispatch({type="prepareSelectionDetails",ids={"item:unlocated"},requestId="requires-details"})==false)
    assert(app:view().selection.count==0 and app.queryText=='name = Nobody' and app:view().plan==nil and app.execution==nil)
    app:shutdown()
end)

test("manual map selection holds its actual source after stale results and later publications",function()
    local app=uiAppFixture();app:attachMap({width=100,height=100});settleUIApp(app)
    assert(app:dispatch({type="addWaypoint",name="Moving camp",point={x=50,y=0,z=0,mapId="ui-map"}}));settleUIApp(app)
    local id=app:view().waypoints[1].id
    assert(app:dispatch({type="query",text='kind = item'}));settleUIApp(app)
    assert(app:dispatch({type="searchVisibility",visible=false}))
    assert(app:dispatch({type="editWaypoint",id=id,name="Moving camp",point={x=70,y=0,z=0,mapId="ui-map"}}));settleUIApp(app)
    assert(app:dispatch({type="inspect",id=id}));settleUIApp(app)
    assert(app:dispatch({type="select",ids={id},selected=true}));assert(app:view().selection.count==1)
    assert(app:dispatch({type="editWaypoint",id=id,name="Moving camp",point={x=90,y=0,z=0,mapId="ui-map"}}));settleUIApp(app)
    assert(app:view().waypoints[1].point.x==90 and app:view().results.total==0)
    assert(app:dispatch({type="prepareSelectionDetails",ids={id},requestId="manual-held"}));settleUIApp(app)
    local details=app:view().selection.details
    assert(details.status=="ready" and details.rows[1].point.x==70 and #details.rows[1].matchedBy==0)
    local work=workspace(app:view());work.app=app;assert(work:createRoute({id}));settleUIApp(app);work:selectionDetails(app:view())
    assert(work.dialog.title=="Create route");assert(activate(work,"Create plan"));settleUIApp(app)
    assert(app:view().plan.stops[1].target.x==70 and app:view().selection.count==1 and app.queryText=='kind = item' and app.execution==nil)
    local token=app:view().selection.details.contextToken
    assert(app:dispatch({type="select",ids={id},selected=false}))
    assert(app:dispatch({type="showSelection",ids={id},selectionContextToken=token})==false and app:view().selection.count==0)
    app:shutdown()
end)

test("a located inspector retains its proved query location after the query changes",function()
    local point={x=60,y=0,z=0,mapId="ui-map"}
    local app=uiAppFixture({records={{id="item:held-inspector",kind="item",name="Held supplies",claims={{id="held:definition",evidence="definition",applicability="matched"}}},
        {id="room:held-inspector",kind="room",name="Held room",point=point,properties={approachRequired=true},claims={{id="held:placement",evidence="placement",applicability="matched",point=point}}}},
        relations={{id="held:source",from="item:held-inspector",to="room:held-inspector",kind="possible_source",claim={evidence="possible_source",applicability="matched"}}}})
    app:attachMap({width=100,height=100});settleUIApp(app)
    assert(app:dispatch({type="query",text='kind = item'}));settleUIApp(app)
    assert(app:dispatch({type="inspect",id="item:held-inspector"}));settleUIApp(app)
    assert(app:dispatch({type="query",text='kind = vehicle'}));settleUIApp(app)
    local work=workspace(app:view());work.app=app;work.browser=function(self,title,rows,pick) self.browserRows=rows;self.pick=pick end
    assert(work:createRoute({"item:held-inspector"}));settleUIApp(app);work:selectionDetails(app:view())
    assert(#work.browserRows==1 and work.browserRows[1].candidate.locationId=="room:held-inspector")
    work.pick(work.browserRows[1]);assert(activate(work,"Create plan"));settleUIApp(app)
    local stop=app:view().plan.stops[1]
    assert(stop.targetId=="item:held-inspector" and stop.locationId=="room:held-inspector" and stop.target.x==60 and stop.approachRequired==true and stop.approachReviewed~=true)
    assert(app:view().selection.count==0 and app.queryText=='kind = vehicle' and app.execution==nil)
    app:shutdown()
end)

local function selectedPlaceApp(count)
    local Catalog=require "KnoxAtlas/Catalog"
    local prefix="place:ui-selection:"
    local function idAt(index) return prefix..string.format("%06d",index) end
    local function indexOf(id)
        if type(id)~="string" or id:sub(1,#prefix)~=prefix then return end
        local index=tonumber(id:sub(#prefix+1))
        if index and index%1==0 and index>=1 and index<=count and idAt(index)==id then return index end
    end
    local function pointAt(index) return {x=index/2,y=0,z=0,mapId="ui-map"} end
    local source=Catalog.recordSource({kind="ui-selection-fixture",count=count,storage={prefix=prefix},signature="ui-selection-"..count,
        idAt=idAt,indexOf=indexOf,pointAt=pointAt,resolve=function(id)
            local index=indexOf(id);if not index then return end
            local point=pointAt(index)
            return {id=id,kind="place",name=id,point=point,claims={{id=id..":placement",evidence="placement",applicability="matched",point=point}}}
        end})
    local app=uiAppFixture({recordSource=source,settings={["search.pageSize"]=20,["route.maxStops"]=300,["route.objective"]="shortest"}})
    app:attachMap({width=100,height=100});settleUIApp(app)
    assert(app:dispatch({type="query",text="kind = place"}));settleUIApp(app)
    assert(app:view().results.total==count)
    assert(app:dispatch({type="selectAll"}));settleUIApp(app)
    assert(app:view().selection.count==count and #app:view().selection.entityIds==math.min(100,count))
    return app,idAt
end

test("actual App off-preview checkboxes counts and route admission use the complete selection",function()
    local app,idAt=selectedPlaceApp(301)
    local work=renderableWorkspace(app:view());work.app=app;work.search=ISTextEntryBox:new("",0,0,200,28);work:sync()
    assert(work.selectionLabel.name:find("301 selected",1,true) and app:view().selection.entityIdsComplete==false)
    local reads=0;local selectionIds=app.selectionIds
    app.selectionIds=function(self,...) reads=reads+1;return selectionIds(self,...) end
    assert(work:createRoute()==false and reads==0 and work.status:find("remaining route stop limit",1,true))
    assert(work:send({type="compareSelection"})==false and work.status:find("301",1,true) and work.status:find("100",1,true))
    assert(app:view().selection.count==301 and app.queryText=="kind = place" and app:view().comparison==nil)
    local list=classes.KnoxAtlasVirtualList:new(0,0,500,100,work,"results")
    list:setRows({{id=idAt(301),name=idAt(301),kind="place"}})
    local checked=false;local old=ISPanelJoypad.prerender;ISPanelJoypad.prerender=function() end
    for _,name in ipairs({"setStencilRect","clearStencilRect","drawRect","drawRectBorder","drawTextRight"}) do list[name]=function() end end
    list.drawText=function(_,text) if text=="x" then checked=true end end
    list:prerender();ISPanelJoypad.prerender=old
    assert(checked and app:selectionContains(idAt(301)),"a selected identity outside the compatibility preview must render checked")
    list:activate(list.rows[1],false,true);assert(not app:selectionContains(idAt(301)) and app:view().selection.count==300)
    list:activate(list.rows[1],false,true);assert(app:selectionContains(idAt(301)) and app:view().selection.count==301)
    app:shutdown()
end)

test("actual App prepares every one of 300 route stops in three bounded ordered batches",function()
    local app,idAt=selectedPlaceApp(300);local work=workspace(app:view());work.app=app
    local reads={};local selectionIds=app.selectionIds
    app.selectionIds=function(self,offset,limit,token)
        local page,failure=selectionIds(self,offset,limit,token)
        reads[#reads+1]={offset=offset,limit=limit,token=token,count=page and #page.ids}
        return page,failure
    end
    local token=app:view().selection.token
    assert(work:createRoute())
    for _=1,3 do settleUIApp(app);work:selectionDetails(app:view()) end
    assert(work.dialog.title=="Create route" and #reads==3)
    for index,read in ipairs(reads) do assert(read.offset==(index-1)*100 and read.limit==100 and read.count==100 and read.token==token) end
    assert(activate(work,"Create plan"));settleUIApp(app)
    local plan=app:view().plan;assert(plan and #plan.stops==300 and app.execution==nil and app:view().selection.count==300)
    for index,stop in ipairs(plan.stops) do assert(stop.targetId==idAt(index) and stop.target.x==index/2 and stop.target.z==0) end
    app:shutdown()
end)

test("actual App show and pin Continue retain bounded batches and reject a changed selection",function()
    local app,idAt=selectedPlaceApp(205);local work=workspace(app:view());work.app=app
    local token=app:view().selection.token
    assert(work:prepareLocations("showSelection"));local preparation=work.selectionPreparation
    assert(preparation.ids==nil and preparation.count==205 and #preparation.batchIds==100 and #preparation.rows==0 and #preparation.preparedIds==0)
    settleUIApp(app);work:selectionDetails(app:view());activate(work,"Show this batch")
    assert(#app.shownIds==100 and app.shownIds[1]==idAt(1) and app.shownIds[100]==idAt(100))
    activate(work,"Continue");assert(preparation.selectionToken==token and preparation.cursor==101 and #preparation.batchIds==100 and preparation.batchIds[1]==idAt(101))
    settleUIApp(app);work:selectionDetails(app:view());activate(work,"Show this batch")
    assert(#app.shownIds==100 and app.shownIds[1]==idAt(101) and app.shownIds[100]==idAt(200))
    activate(work,"Continue");settleUIApp(app);work:selectionDetails(app:view());activate(work,"Show this batch")
    assert(#app.shownIds==5 and app.shownIds[1]==idAt(201) and app.shownIds[5]==idAt(205) and work.dialog.description:find("201 - 205 / 205",1,true))
    assert(work:prepareLocations("pinSelection"));settleUIApp(app);work:selectionDetails(app:view());activate(work,"Pin this batch");settleUIApp(app)
    assert(app.annotations[idAt(1)].pinned and app.annotations[idAt(100)].pinned and app.annotations[idAt(101)]==nil)
    activate(work,"Continue");settleUIApp(app);work:selectionDetails(app:view())
    assert(app:dispatch({type="select",ids={idAt(205)},selected=false}))
    activate(work,"Pin this batch")
    assert(app.annotations[idAt(101)]==nil and app:view().selection.count==204 and work.status:find("selection",1,true) and app.execution==nil)
    assert(work:prepareLocations("showSelection"));settleUIApp(app);work:selectionDetails(app:view());activate(work,"Show this batch")
    assert(app:dispatch({type="select",ids={idAt(205)},selected=true}))
    activate(work,"Continue")
    assert(work.dialog.title=="Selection locations unavailable" and work.selectionPreparation==nil and app:view().selection.count==205)
    app:shutdown()
end)

test("tag prompts hold their original full selection token and reject replacement selections",function()
    local app,idAt=selectedPlaceApp(105);local work=workspace(app:view());work.app=app
    work.browser=function(self,title,rows,pick) self.pick=pick end
    work:selectionActions();work.pick({id="tag"})
    assert(app:dispatch({type="select",ids={idAt(105)},selected=false}))
    assert(activate(work,"Save",{tags="supplies"})==false and app.annotations[idAt(1)]==nil and app:view().selection.count==104)
    work:selectionActions();work.pick({id="tag"});assert(activate(work,"Save",{tags="supplies"}));settleUIApp(app)
    assert(app.annotations[idAt(1)].tags[1]=="supplies" and app.annotations[idAt(104)].tags[1]=="supplies" and app.annotations[idAt(105)]==nil)
    app:shutdown()
end)

test("Save collection holds its prompt token and saves the full selection beyond the preview",function()
    local app,idAt=selectedPlaceApp(105);local work=renderableWorkspace(app:view());work.app=app;work.children={}
    work.prompt=function(self,title,key,value,run) self.saveCollection=run end
    work:createChildren();work.selectionButtons[2]:forceClick()
    assert(app:dispatch({type="select",ids={idAt(105)},selected=false}))
    assert(work.saveCollection("Stale collection")==false and #app.collections==0)
    work.selectionButtons[2]:forceClick();assert(work.saveCollection("Held collection"));settleUIApp(app)
    assert(#app.collections==1 and app.collections[1].name=="Held collection" and #app.collections[1].entityIds==104)
    for index,id in ipairs(app.collections[1].entityIds) do assert(id==idAt(index)) end
    assert(app:view().selection.count==104 and #app:view().selection.entityIds==100 and app.execution==nil)
    app:shutdown()
end)

test("selection preparation rejects a changed token before opening a route form",function()
    local view={selection={entityIds={"located"},token="original"}};local work,app=workspace(view)
    assert(work:createRoute());local requestId=app.action.requestId
    view.selection.token="replacement"
    view.selection.details={requestId=requestId,status="ready",contextToken="held",rows={{id="located",point={x=1,y=0,z=0}}}}
    work:selectionDetails(view)
    assert(work.dialog.title=="Selection locations unavailable" and app.action.type=="prepareSelectionDetails")
end)

test("selection tray discloses pending hidden counts without claiming zero hidden identities",function()
    local view={selection={entityIds={"first"},count=100000,hiddenCountPending=true},results={text="",rows={},total=0}}
    local work=renderableWorkspace(view);work.search=ISTextEntryBox:new("",0,0,200,28);work:sync()
    assert(work.selectionLabel.name=="100000 selected | Counting hidden selections")
    view.selection.hiddenCountPending=false;view.selection.hiddenCount=99999;view.revision=1;work:sync()
    assert(work.selectionLabel.name=="100000 selected | 99999 hidden by current filters")
end)

test("basic App names and checkboxes render before locations and Inspect and Route request them",function()
    local Catalog=require "KnoxAtlas/Catalog"
    local records,relations={},{}
    local roomPoint={x=60,y=0,z=1,mapId="ui-map"}
    for index=1,21 do
        local id=string.format("item:deferred:%02d",index)
        records[#records+1]={id=id,kind="item",name=string.format("Supply %02d",index),claims={{id=id..":definition",evidence="definition",applicability="matched"}}}
        relations[#relations+1]={id=id..":source",from=id,to="room:deferred",kind="possible_source",claim={evidence="possible_source",applicability="matched"}}
    end
    records[#records+1]={id="room:deferred",kind="room",name="Upstairs supply room",point=roomPoint,claims={{id="room:deferred:placement",evidence="placement",applicability="matched",point=roomPoint}}}
    local app=uiAppFixture({records=records,relations=relations,settings={["search.pageSize"]=20}})
    app:attachMap({width=100,height=100});settleUIApp(app)
    local reads=0;local relationReader=Catalog.relations
    Catalog.relations=function(catalog,id,...)
        if id:sub(1,14)=="item:deferred:" then reads=reads+1 end
        return relationReader(catalog,id,...)
    end
    assert(app:dispatch({type="query",text="kind = item"}))
    local work=renderableWorkspace(app:view());work.app=app;work.search=ISTextEntryBox:new("",0,0,200,28);work:sync()
    assert(work.list.emptyText=="Searching..." and work.resultCount.tooltip:find("Searching...",1,true))
    settleUIApp(app);work:sync()
    assert(reads==0 and #work.list.rows==20 and work.list.rows[1].name=="Supply 01")
    assert(work.list.rows[1].detailsPending and work.list.rows[1].locationsComplete==nil and work.pageSelect.enable)
    local list=classes.KnoxAtlasVirtualList:new(0,0,300,100,work,"results");list:setRows(work.list.rows)
    list:activate(list.rows[1],false,true);work:sync()
    assert(app:view().selection.count==1 and app:selectionContains("item:deferred:01") and reads==0)
    local drawn={};local prerender=ISPanelJoypad.prerender;ISPanelJoypad.prerender=function() end
    for _,name in ipairs({"setStencilRect","clearStencilRect","drawRect","drawRectBorder","drawTextRight"}) do list[name]=function() end end
    list.drawText=function(_,text) drawn[#drawn+1]=text end;list:prerender();ISPanelJoypad.prerender=prerender
    local shown=table.concat(drawn," ")
    assert(shown:find("Supply 01",1,true) and shown:find("Locations not prepared",1,true) and shown:find("x",1,true) and not shown:find("Loading",1,true) and reads==0)
    list:activate(list.rows[1],false,false);work:sync()
    assert(app:view().inspector.detailsPending and table.concat(work.rightLines," "):find("Preparing inspector locations...",1,true))
    assert(app:view().selection.count==1 and app:view().plan==nil and app.execution==nil)
    settleUIApp(app);work:sync()
    assert(reads>0 and app:view().inspector.locationsPrepared and not app:view().inspector.detailsPending)
    local previous=reads
    work:changePage(1);work:sync()
    assert(#work.list.rows==0 and not work.pageSelect.enable and app:view().results.pagePending)
    list:activate(list.rows[1],false,true);list:activate(list.rows[1],false,false);list:activate(list.rows[1],true,false)
    assert(app:view().selection.count==1 and app:view().plan==nil)
    settleUIApp(app);work:sync()
    assert(#work.list.rows==1 and work.list.rows[1].name=="Supply 21" and reads==previous)
    work.browser=function(self,title,rows,pick) self.browserTitle=title;self.browserRows=rows;self.pick=pick end
    list:setRows(work.list.rows);list:activate(list.rows[1],true,false)
    assert(app:view().selection.details.status=="pending" and app:view().plan==nil)
    settleUIApp(app);work:selectionDetails(app:view())
    assert(reads>previous and work.browserTitle=="Choose a location candidate" and #work.browserRows==1)
    work.pick(work.browserRows[1]);assert(work.dialog.title=="Create route" and app:view().plan==nil)
    assert(activate(work,"Create plan"));settleUIApp(app)
    assert(app:view().plan.stops[1].targetId=="item:deferred:21" and app:view().plan.stops[1].locationId=="room:deferred" and app:view().plan.stops[1].target.z==1)
    assert(app:view().selection.count==1 and app.execution==nil)
    Catalog.relations=relationReader;app:shutdown()
end)

test("empty map and floor facets explain unprepared joins without inventing a filter value",function()
    local facet={values={},partial=true,partialReason="joined_locations_not_prepared",unpreparedCount=21,unknown=21}
    local view={results={facets={map=facet,floor=facet}}}
    local work,app=formWorkspace(view)
    work:facetPicker("floor")
    local text={};local list
    for _,child in ipairs(work.sheet.body.children) do
        if child.name then text[#text+1]=child.name end
        if child.kind=="facet" then list=child end
    end
    assert(table.concat(text," "):find("Values include direct locations only.",1,true))
    assert(table.concat(text," "):find("21 results with unprepared locations",1,true))
    assert(list and #list.rows==0 and list.emptyText=="Locations not prepared")
    work.browser=function(self,title,rows,pick) self.rows=rows;self.pick=pick end
    work:showFacets(view.results.facets)
    local count=0
    for _,row in ipairs(work.rows) do
        if row.coverage then count=count+1;assert(row.subtitle:find("direct locations only",1,true));work.pick(row) end
    end
    assert(count==2 and app.action==nil)
end)

test("inspector preparation and cancellation errors remain visible without a false missing-location conclusion",function()
    local view={mode="Explore",inspector={entity={id="item:pending",kind="item",name="Pending supplies"},detailsPending=true,locationsPrepared=false}}
    local work=renderableWorkspace(view);work:sync()
    local shown=table.concat(work.rightLines," ")
    assert(shown:find("Preparing inspector locations...",1,true) and not shown:find("No location evidence",1,true))
    view.inspector.detailsPending=nil;view.inspector.detailsError="The source changed. Inspect again.";work:sync()
    shown=table.concat(work.rightLines," ")
    assert(shown:find("Inspector locations unavailable",1,true) and shown:find("The source changed.",1,true) and not shown:find("Preparing inspector",1,true))
    assert(work.inspectorText:find(view.inspector.detailsError,1,true))
end)

test("Clear selection closes active preparation and rejects its late result while preserving user state",function()
    local app,idAt=selectedPlaceApp(130)
    assert(app:dispatch({type="inspect",id=idAt(1)}));settleUIApp(app)
    assert(app:dispatch({type="createPlan",targets={{label="Retained stop",point={x=10,y=0,z=0,mapId="ui-map"}}},origin={mode="current"}}));settleUIApp(app)
    local work=workspace(app:view());work.app=app
    assert(work:prepareLocations("showSelection"));settleUIApp(app);work:selectionDetails(app:view());activate(work,"Show this batch")
    assert(work:prepareLocations("pinSelection"));settleUIApp(app);work:selectionDetails(app:view());activate(work,"Pin this batch");settleUIApp(app)
    local inspector,plan,shown,pins=app.inspector,app.plan,app.shownIds,app.annotations
    local query,token=app.queryText,app:view().selection.token
    work=formWorkspace(app:view());work.app=app
    assert(work:prepareLocations("createPlan",{idAt(130)}));local preparation=work.selectionPreparation;local preparing=work.sheet
    assert(preparation and preparing and app:view().selection.details.status=="pending")
    work:selectionActions();local clear;local list=browserList(work.sheet)
    for _,row in ipairs(list.rows) do if row.name=="Clear selection" then clear=row end end
    assert(clear);list:activate(clear,false,false)
    assert(work.sheet==nil and preparing.visible==false and work.selectionPreparation==nil and app:view().selection.count==0 and app:view().selection.token~=token)
    assert(app.queryText==query and app.inspector==inspector and app.plan==plan and app.shownIds==shown and app.annotations==pins and pins[idAt(1)].pinned)
    settleUIApp(app)
    work:selectionDetails({selection={details={requestId=preparation.requestId,status="ready",rows={{id=idAt(130),point={x=1,y=0,z=0,mapId="ui-map"}}},contextToken="late"}}})
    assert(work.selectionPreparation==nil and app:view().selection.count==0 and app.plan==plan and app.execution==nil)
    app:shutdown()
end)

if KnoxAtlasSelectionCapacity then
    test("native Clear selection releases a held 100000 identities without enumerating them",function()
        local SelectionRefs=require "KnoxAtlas/SelectionRefs"
        local app,idAt=selectedPlaceApp(100000)
        assert(app:dispatch({type="query",text='id = "'..idAt(100000)..'"'}));settleUIApp(app)
        assert(app:view().selection.hiddenCount==99999)
        local work=workspace(app:view());work.app=app
        assert(work:prepareLocations("showSelection"));local preparation=work.selectionPreparation
        local held,query,results=app.selectionRefs,app.queryText,app.results
        local each=SelectionRefs.each;local reads=0
        SelectionRefs.each=function(refs,...) if refs==held then reads=reads+1;error("Clear selection enumerated the held identities") end;return each(refs,...) end
        work.browser=function(self,title,rows,pick) self.rows=rows;self.pick=pick end
        work.closeSheet=function() end
        work:selectionActions()
        for _,row in ipairs(work.rows) do if row.id=="clear" then work.pick(row) end end
        assert(reads==0 and work.selectionPreparation==nil and app:view().selection.count==0 and app:view().selection.hiddenCount==0 and app.queryText==query and app.results==results)
        settleUIApp(app);work:selectionDetails(app:view())
        assert(reads==0 and app:view().selection.count==0 and app.plan==nil and #app.shownIds==0 and app.execution==nil)
        assert(app:view().selection.details.requestId==preparation.requestId and app:view().selection.details.status=="error")
        SelectionRefs.each=each;app:shutdown()
    end)
    test("native compact 100000-selection UI consumes bounded stable pages and revokes changed contexts",function()
        local app,idAt=selectedPlaceApp(100000);local work=workspace(app:view());work.app=app
        local token=app:view().selection.token
        local tail=assert(app:selectionIds(99900,100,token))
        assert(tail.count==100000 and tail.complete and #tail.ids==100 and tail.ids[1]==idAt(99901) and tail.ids[100]==idAt(100000))
        assert(app:selectionContains(idAt(100000)) and app:view().selection.entityIdsComplete==false)
        assert(work:createRoute()==false and work.status:find("remaining route stop limit",1,true))
        assert(work:send({type="compareSelection"})==false and work.status:find("100000",1,true) and work.status:find("100",1,true))
        assert(app:view().selection.count==100000 and app.queryText=="kind = place")
        assert(work:prepareLocations("showSelection"));local preparation=work.selectionPreparation
        assert(preparation.ids==nil and #preparation.batchIds==100 and #preparation.rows==0 and #preparation.preparedIds==0)
        settleUIApp(app);work:selectionDetails(app:view());activate(work,"Show this batch")
        assert(#app.shownIds==100 and app.shownIds[1]==idAt(1) and app.shownIds[100]==idAt(100))
        assert(app:dispatch({type="query",text='id = "'..idAt(100000)..'"'}));settleUIApp(app)
        assert(app:view().results.total==1 and app:view().selection.count==100000 and app:view().selection.token==token and app:view().selection.hiddenCount==99999)
        activate(work,"Continue");assert(preparation.cursor==101 and #preparation.batchIds==100 and preparation.batchIds[1]==idAt(101))
        settleUIApp(app);work:selectionDetails(app:view());activate(work,"Show this batch")
        assert(#app.shownIds==100 and app.shownIds[1]==idAt(101) and app.shownIds[100]==idAt(200) and app.execution==nil)
        assert(work:prepareLocations("pinSelection"));settleUIApp(app);work:selectionDetails(app:view());activate(work,"Pin this batch");settleUIApp(app)
        assert(app.annotations[idAt(1)].pinned and app.annotations[idAt(100)].pinned and app.annotations[idAt(101)]==nil)
        local originalMap=app.scope.maps;app.scope.maps="replacement-map";app:publish()
        activate(work,"Continue")
        assert(work.dialog.title=="Selection locations unavailable" and work.selectionPreparation==nil and app.annotations[idAt(101)]==nil)
        app.scope.maps=originalMap;app:publish()
        assert(app:view().selection.count==100000 and #app:view().selection.entityIds==100 and app.execution==nil)
        local heldToken=app:view().selection.token
        assert(app:dispatch({type="select",ids={idAt(1)},selected=false}))
        assert(app:selectionIds(99899,100,heldToken)==nil)
        local afterRemoval=assert(app:selectionIds(99899,100,app:view().selection.token))
        assert(afterRemoval.count==99999 and afterRemoval.complete and #afterRemoval.ids==100 and afterRemoval.ids[1]==idAt(99901) and afterRemoval.ids[100]==idAt(100000))
        app:shutdown()
    end)
end

test("Compact location candidates keep explicit room choice and approach metadata",function()
    local Candidates=require "KnoxAtlas/LocationCandidates"
    local point={x=50,y=60,z=2,mapId="fixture-map"}
    local builder=Candidates.builder({},256,function(reason) error(reason) end)
    local root={id="item:Choice",depth=0}
    for _,name in ipairs({"First","Second"}) do
        local target={id="room:"..name,kind="room",properties={approachRequired=true,approachReason="Review the room approach."},claims={}}
        local edge={id="choice:"..name,from=root.id,to=target.id,claim={id="claim:"..name,evidence="possible_source",sourceId="fixture"}}
        assert(builder.add(target,point,{id=target.id,depth=1,parent=root,edge=edge},target.id))
    end
    local row={id=root.id,name="Choice",kind="item",locationCount=1,locationCandidates=builder.finish(),locationsComplete=false,requiresLocationChoice=true}
    local selected
    local work=setmetatable({},{__index=Workspace})
    work.browser=function(_,_,choices,choose,description)
        assert(#choices==2 and description:find("partial",1,true))
        assert(choices[1].candidate.locationId=="room:First" and choices[2].candidate.locationId=="room:Second")
        choose(choices[2])
    end
    work.form=function() error("A compact candidate must not be mistaken for an empty list") end
    work:resolveLocations({row},function(targets) selected=targets end)
    assert(#selected==1 and selected[1].id==root.id and selected[1].locationId=="room:Second")
    assert(selected[1].target.x==50 and selected[1].target.y==60 and selected[1].target.z==2)
    assert(selected[1].approachRequired==true and selected[1].approachReason=="Review the room approach.")
end)

test("Tab makes route keyboard ownership visible through preview Apply Undo and modal focus",function()
    local app=uiAppFixture(); app:attachMap({width=100,height=100}); settleUIApp(app)
    assert(app:dispatch({type="createPlan",targets={{id="a",label="A",point={x=10,y=0,z=0,mapId="ui-map"}},
        {id="b",label="B",point={x=80,y=0,z=0,mapId="ui-map"}}},origin={mode="current"}})); settleUIApp(app)
    assert(app:dispatch({type="setMode",mode="Plan"}))
    local a,b=app:view().plan.stops[1].id,app:view().plan.stops[2].id
    assert(app:dispatch({type="editPlan",edit={type="updateStop",stopId=a,changes={durationSeconds=60}}})); settleUIApp(app)
    assert(app:dispatch({type="editPlan",edit={type="updateStop",stopId=b,changes={durationSeconds=120}}})); settleUIApp(app)
    local work=renderableWorkspace(app:view()); work.app=app; work.children={}; work.form=Workspace.form
    work.search=ISTextEntryBox:new("",0,0,200,28)
    local oldManager,oldPrerender,oldCtrl=getTextManager,ISPanelJoypad.prerender,isCtrlKeyDown
    local manager=nativeSmallFont(); getTextManager=function() return manager end
    ISPanelJoypad.prerender=function() end
    local ctrl=false; isCtrlKeyDown=function() return ctrl end
    local list=classes.KnoxAtlasVirtualList:new(0,0,480,300,work,"route"); work.routeList=list
    list.focus=false; list.setJoypadFocused=function(self,enabled) self.joypadFocused=enabled end
    work.allJoypadButtons={work.search,list,work.routeTools[1]}; work:sync()
    for index,row in ipairs(list.rows) do if row.id==a then list.cursor=index end end
    local function frame()
        local output={border=false,hint=false,text={}}
        list.setStencilRect=function() end; list.clearStencilRect=function() end; list.drawRect=function() end; list.drawTextRight=function() end
        list.drawRectBorder=function(_,x,y,width,height)
            if x<=1 and y<=1 and width>=list.width-2 and height>=list.height-2 then output.border=true end
        end
        list.drawText=function(_,text,x,y)
            output.text[#output.text+1]=text
            if text:find("Ctrl+Up/Down",1,true) then
                output.hint=true
                local top=(list.cursor-list.top)*list.rowHeight
                assert(y>=top and y+manager:getFontHeight(UIFont.Small)<=top+list.rowHeight,"the hint belongs to the selected stop")
            end
            assert(x+manager:MeasureStringX(UIFont.Small,text)<=list.width-10,"native font text must fit the route list")
        end
        list:prerender(); return output
    end
    local plain=frame(); assert(not plain.border and not plain.hint and table.concat(plain.text," "):find("1. A",1,true),"selection alone cannot claim keyboard focus")
    work:keyboard(Keyboard.KEY_TAB); assert(work.keyboardControl==work.search and not frame().border)
    work:keyboard(Keyboard.KEY_TAB)
    local focused=frame(); assert(work.keyboardControl==list and focused.border and focused.hint,"Tab must show both route focus and its reorder shortcut")
    local selected=list.cursor; work:keyboard(Keyboard.KEY_DOWN)
    assert(list.cursor==selected+1 and app:view().preview==nil and frame().border and not frame().hint,"ordinary Down selects a travel leg without proposing an edit")
    work:keyboard(Keyboard.KEY_UP); assert(list.cursor==selected and frame().hint and app:view().preview==nil)
    ctrl=true; work:keyboard(Keyboard.KEY_DOWN); ctrl=false; settleUIApp(app); work:sync()
    local preview=app:view().preview
    assert(preview and preview.status=="ready" and preview.plan.stops[1].id==b and preview.plan.stops[2].id==a and app:view().plan.stops[1].id==a,"Ctrl+Down must preview B/A while A/B stays committed")
    assert(preview.plan.stops[1].target.x==80 and preview.plan.stops[1].durationSeconds==120 and preview.plan.stops[2].target.x==10 and preview.plan.stops[2].durationSeconds==60)
    assert(frame().border and frame().hint)
    work:previewActions(); assert(work.sheet and work.keyboardControl==nil and not frame().border and not frame().hint,"review owns focus even if the list retains its old focus flag")
    work:keyboard(Keyboard.KEY_TAB); assert(work.keyboardControl~=list and not frame().border)
    work.sheet.actionButtons[1]:forceClick(); settleUIApp(app); work:sync()
    assert(not work.sheet and app:view().preview==nil and app:view().plan.stops[1].id==b and app:view().plan.stops[2].id==a and not frame().border)
    assert(work:send({type="undo"})); settleUIApp(app); work:sync()
    local restored=app:view().plan
    assert(restored.stops[1].id==a and restored.stops[1].target.x==10 and restored.stops[1].durationSeconds==60 and restored.stops[2].id==b and restored.stops[2].target.x==80 and restored.stops[2].durationSeconds==120)
    work:keyboard(Keyboard.KEY_TAB); work:keyboard(Keyboard.KEY_TAB); assert(frame().border and frame().hint)
    work:keyboard(Keyboard.KEY_TAB); assert(not frame().border and not frame().hint)
    work:keyboard(Keyboard.KEY_TAB); assert(work.keyboardControl==work.search and not frame().border)
    work:keyboard(Keyboard.KEY_TAB); assert(frame().border and frame().hint,"focus must return after traversing search")
    work:form("Edit stop",{},{{label="Cancel",run=function() end}})
    work.sheet.actionButtons[1]:forceClick(); assert(not work.sheet and work.keyboardControl==nil and not frame().border and not frame().hint,"Cancel cannot leave a visible focus claim behind")
    work:keyboard(Keyboard.KEY_TAB); work:keyboard(Keyboard.KEY_TAB); assert(frame().border and frame().hint)
    local current=list.rows[list.cursor]; current.stopIndex=99; assert(not frame().hint,"a stale row cannot advertise an edit")
    current.stopIndex=1; restored.stops[1].locked=true; assert(not frame().hint,"a locked stop cannot advertise reordering")
    restored.stops[1].locked=false
    list.width=240; assert(frame().border,"a narrow list must keep its focus border")
    getTextManager,ISPanelJoypad.prerender,isCtrlKeyDown=oldManager,oldPrerender,oldCtrl
    app:shutdown()
end)

test("native text entry Tab leaves search once and respects modal fields and editing",function()
    local oldKeyboard,oldGameKeyboard,oldCore,oldShift,oldCtrl=Keyboard,GameKeyboard,getCore,isShiftKeyDown,isCtrlKeyDown
    local oldNew,oldInitialise,oldLayout,oldPrerender=ISTextEntryBox.new,Workspace.initialise,Workspace.layout,ISPanelJoypad.prerender
    Keyboard={KEY_TAB=15,KEY_ESCAPE=1,KEY_RETURN=28,KEY_UP=200,KEY_DOWN=208,KEY_LEFT=203,KEY_RIGHT=205}
    local textFocus,shift,ctrl=nil,false,false
    local eaten,nativeOther,nativeArrows={},{},{}
    GameKeyboard={eatKeyPress=function(key) eaten[key]=true end}
    getCore=function() return {isDoingTextEntry=function() return textFocus~=nil end,getScreenWidth=function() return 1280 end,getScreenHeight=function() return 720 end} end
    isShiftKeyDown=function() return shift end; isCtrlKeyDown=function() return ctrl end
    ISTextEntryBox.new=function(self,...)
        local control=oldNew(self,...)
        control.focus=function(self)
            if textFocus then textFocus.focused=false end
            textFocus=self; self.focused=true
        end
        control.unfocus=function(self) self.focused=false; if textFocus==self then textFocus=nil end end
        control.isFocused=function(self) return textFocus==self end
        control.onOtherKey=function(self,key) nativeOther[#nativeOther+1]={control=self,key=key}; return "stock callback" end
        control.setMultipleLine=function(self,value) self.multipleLine=value end
        control.setMaxLines=function(self,value) self.maxLines=value end
        control.setJoypadFocused=function(self,value) self.joypadFocused=value; if value then self:focus() else self:unfocus() end end
        return control
    end
    local app=uiAppFixture(); app:attachMap({width=100,height=100}); settleUIApp(app)
    assert(app:dispatch({type="createPlan",targets={{id="a",label="A",point={x=10,y=0,z=0,mapId="ui-map"}},
        {id="b",label="B",point={x=80,y=0,z=0,mapId="ui-map"}}},origin={mode="current"}})); settleUIApp(app)
    assert(app:dispatch({type="setMode",mode="Plan"}))
    Workspace.initialise=function(self) self:createChildren() end; Workspace.layout=function() end
    local map=element(0,0,1280,720); local detach=UI.attach(map,app); local work=map.children[1]
    Workspace.initialise,Workspace.layout=oldInitialise,oldLayout
    local list=work.routeList
    list.focus=false; list.setJoypadFocused=function(self,value) self.joypadFocused=value end
    work.allJoypadButtons={work.headerButtons[1],work.search,list,work.routeTools[1]}; work:sync()
    for index,row in ipairs(list.rows) do if row.id==app:view().plan.stops[1].id then list.cursor=index end end
    local function nativeStroke(key,backward,character)
        shift=backward==true
        local entry=textFocus
        if entry then
            if key==15 or key==1 then
                if entry.onOtherKey then entry:onOtherKey(key) end
                if key==1 then eaten[key]=true end
            elseif key==28 then
                if entry.multipleLine then entry:setText(entry:getText().."\n")
                elseif entry.onCommandEntered then entry:onCommandEntered() end
            elseif key==200 or key==208 or key==203 or key==205 then nativeArrows[#nativeArrows+1]=key
            elseif character then entry:setText(entry:getText()..character); if entry.onTextChange then entry:onTextChange() end end
        end
        if eaten[key] then eaten[key]=nil
        elseif not textFocus then map:onKeyRelease(key) end
        shift=false
    end
    local function frame()
        local border,hint=false,false
        ISPanelJoypad.prerender=function() end
        list.setStencilRect=function() end; list.clearStencilRect=function() end; list.drawRect=function() end; list.drawTextRight=function() end
        list.drawRectBorder=function(_,x,y,width,height) if x<=1 and y<=1 and width>=list.width-2 and height>=list.height-2 then border=true end end
        list.drawText=function(_,text) if text:find("Ctrl+Up/Down",1,true) then hint=true end end
        list:prerender(); return border,hint
    end
    nativeStroke(15); assert(work.keyboardControl==work.headerButtons[1],"the first Tab starts at the header")
    nativeStroke(15); assert(work.keyboardControl==work.search and textFocus==work.search,"the second Tab focuses native search")
    nativeStroke(15)
    assert(work.keyboardControl==list and textFocus==nil,"native text entry Tab must leave search exactly once for the route list")
    local border,hint=frame(); assert(border and hint,"the reached route list must show its focus border and reorder shortcut")
    assert(work.search:getText()=="" and #nativeOther==0 and app:view().preview==nil,"Tab cannot insert text, call an unrelated callback, or propose an edit")
    nativeStroke(15,true); assert(textFocus==work.search and work.keyboardControl==work.search,"Shift+Tab returns to search")
    nativeStroke(15,true); assert(textFocus==nil and work.keyboardControl==work.headerButtons[1],"native Shift+Tab leaves search once for the preceding header")
    nativeStroke(15); assert(textFocus==work.search)
    nativeStroke(30,false,"Depot"); assert(work.search:getText()=="Depot" and work.pendingText=="Depot")
    for _,key in ipairs({203,205,200,208}) do nativeStroke(key) end
    assert(#nativeArrows==4 and work.keyboardControl==work.search and app:view().preview==nil,"native text arrows cannot move or reorder the route list")
    local originalSearch=work.runSearch; local submissions=0
    work.runSearch=function(self) submissions=submissions+1; return originalSearch(self) end
    nativeStroke(28); assert(submissions==1 and work.querySubmission.text=="Depot","native Enter must submit the unchanged search callback once")
    assert(work.search:onOtherKey(1)=="stock callback" and nativeOther[#nativeOther].control==work.search and nativeOther[#nativeOther].key==1,"non-Tab callbacks retain the stock delegation contract")
    local cancelled=0
    work:form("Edit stop",{{key="name",value="Depot"},{key="note",value="Authored note",multiline=true}},{{label="Cancel",run=function() cancelled=cancelled+1 end}})
    local sheet=work.sheet; local name,note=sheet.controls.name.control,sheet.controls.note.control
    sheet.allJoypadButtons={name,note,sheet.actionButtons[1]}
    note:focus(); work.keyboardControl=work.headerButtons[1]
    nativeStroke(15); assert(work.keyboardControl==sheet.actionButtons[1] and textFocus==nil and work.sheet==sheet,"Tab from a mouse-focused multiline field reaches its modal Cancel once")
    assert(note:getText()=="Authored note" and name:getText()=="Depot" and work.search:getText()=="Depot","modal Tab cannot add a tab, newline, or change another entry")
    nativeStroke(15,true); assert(work.keyboardControl==note and textFocus==note)
    nativeStroke(15,true); assert(work.keyboardControl==name and textFocus==name,"native Shift+Tab traverses text fields within the modal")
    nativeStroke(15,true); assert(work.keyboardControl==sheet.actionButtons[1] and textFocus==nil and work.sheet==sheet,"backward traversal wraps inside the modal")
    nativeStroke(28); assert(cancelled==1 and not work.sheet and work.keyboardControl==nil and textFocus==nil,"Cancel must close its modal once and release text focus")
    local browser,browserList,search=work:browser("Choose stop",{{id="a",name="Depot"},{id="b",name="Camp"}},function() end)
    browserList.focus=false; browserList.setJoypadFocused=function(self,value) self.joypadFocused=value end
    browser.allJoypadButtons={search,browserList,browser.actionButtons[1]}
    search:focus(); nativeStroke(15)
    assert(work.keyboardControl==browserList and textFocus==nil and work.sheet==browser,"browser search shares the owning Workspace navigation")
    nativeStroke(15,true); assert(textFocus==search and work.keyboardControl==search)
    nativeStroke(15,true); assert(work.keyboardControl==browser.actionButtons[1] and textFocus==nil,"browser Shift+Tab wraps within its modal")
    nativeStroke(28); assert(not work.sheet)
    work.search:setJoypadFocused(true); assert(textFocus==work.search and work.search.joypadFocused)
    work.search:setJoypadFocused(false); assert(textFocus==nil and not work.search.joypadFocused,"native controller text focus keeps its original callback")
    detach(); app:shutdown()
    ISTextEntryBox.new,Workspace.initialise,Workspace.layout,ISPanelJoypad.prerender=oldNew,oldInitialise,oldLayout,oldPrerender
    Keyboard,GameKeyboard,getCore,isShiftKeyDown,isCtrlKeyDown=oldKeyboard,oldGameKeyboard,oldCore,oldShift,oldCtrl
end)

print("PASS "..passed.." UI dataflow cases. Native rendering and controller routing require in-game verification.")
