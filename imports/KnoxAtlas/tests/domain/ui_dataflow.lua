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

local UI=require "KnoxAtlas/UI"
local Overlay=require "KnoxAtlas/MapOverlay"
local Routing=require "KnoxAtlas/Routing"
local Settings=require "KnoxAtlas/Settings"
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
    local app={playerNum=0,view=function() return view end,dispatch=function(self,action) self.action=action; return true end}
    local work=setmetatable({app=app},{__index=Workspace})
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

test("a native unknown-level street remains bindable after selecting a section",function()
    local points={{x=0,y=0},{x=100,y=0}}
    local graph=finish(Routing.graphJob({{id="road",sourceId="native",mapSignature="map",points=points}}))
    local section=Overlay.section({id="road",geometry=points,anchor={sourceId="native",mapSignature="map"}},1,0.5,80)
    assert(section.geometry[1].z==nil and section.geometry[2].z==nil and section.anchor.z==nil,"a selected street cannot invent ground-level evidence")
    local bound,warnings=Routing.bindChoices(graph,{{id="chosen",mode="must",direction="either",anchor=section.anchor}})
    assert(bound[1].binding=="matched" and #warnings==0,"the selected native interval must match its source street")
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

test("diagnostic display is opt-in and reports the actual background job counts",function()
    local view={settings={values=Settings.defaults()},diagnostics={jobs={queued={{key="query"},{key="roads"}},completed=9,failed=1}}}
    local work=workspace(view); work.active=true; work.status=""; work.width=1280; work.height=720
    local text={}; work.drawText=function(_,value) text[#text+1]=value end
    work:render(); assert(#text==1,"disabled diagnostics must not occupy the map")
    view.settings.values["performance.diagnostics"]=true; text={}; work:render()
    assert(#text==2 and text[2]:find("Background jobs 2",1,true) and text[2]:find("Completed 9",1,true) and text[2]:find("Failed 1",1,true))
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
function Element:getChildren() return self.children end
function Element:setVisible(value) self.visible=value end
function Element:isReallyVisible() return self.visible~=false end
function Element:initialise() end
function Element:render() end
function Element:unfocus() self.focused=false end
function Element:focus() self.focused=true end
function Element:setClearButton() end
function Element:addScrollBars() end
function Element:setScrollChildren() end
function Element:setScrollHeight(value) self.scrollHeight=value end
function Element:getScrollHeight() return self.scrollHeight or self.height end
function Element:getYScroll() return self.scroll or 0 end
function Element:setYScroll(value) self.scroll=value end
function Element:setWantKeyEvents() end
function Element:setWantMouseEvents() end
function Element:autoGenerateJoypadButtonsLists() end
function Element:addChild(child) self.children[#self.children+1]=child; child.parent=self end
function Element:removeChild(child) for i=#self.children,1,-1 do if self.children[i]==child then table.remove(self.children,i) end end end
function Element:insertNewLineOfButtons(control) self.joypadButtonsY[#self.joypadButtonsY+1]={control}; self.allJoypadButtons[#self.allJoypadButtons+1]=control end
function Element:removeListOfButtons(row) for i,value in ipairs(self.joypadButtonsY) do if value==row then table.remove(self.joypadButtonsY,i); break end end end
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
    local control=element(x,y,w,h); control.text=text
    control.getText=function(self) return self.text end
    control.setText=function(self,value) self.text=value end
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
    work.facetButtons=controls({108,108,108,108,108})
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

test("revisit percentages require both the requested display mode and calibrated evidence",function()
    local forecast={status="calibrated",probability=0.6,message="Useful revisit",evidence="held-out calibration"}
    local view={mode="Memory",settings={values=Settings.defaults()},inspector={id="crate",properties={memoryId="crate",forecasts={tools=forecast}}}}
    local work=renderableWorkspace(view)
    work:sync(); assert(not work.inspectorText:find("60%",1,true),"qualitative mode cannot display a percentage")
    view.settings.values["respawn.display"]="validated_percent"
    work:sync(); assert(work.inspectorText:find("60%",1,true))
    forecast.status="uncalibrated"
    work:sync(); assert(not work.inspectorText:find("60%",1,true),"an uncalibrated estimate cannot become a percentage through a display preference")
end)

test("compact guidance remains available without creating a world map and detaches cleanly",function()
    local managed={}
    Element.addToUIManager=function(self) managed[self]=true end
    Element.removeFromUIManager=function(self) managed[self]=nil end
    local keyHandler
    Events={OnKeyPressed={Add=function(handler) keyHandler=handler end,Remove=function(handler) if keyHandler==handler then keyHandler=nil end end}}
    getPlayerScreenWidth=function() return 1280 end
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

test("native guidance cues are optional, deduplicated, and stop when guidance pauses",function()
    local sounds={}
    getSoundManager=function() return {playUISound=function(_,sound) sounds[#sounds+1]=sound end} end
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

print("PASS "..passed.." UI dataflow cases. Native rendering and controller routing require in-game verification.")
