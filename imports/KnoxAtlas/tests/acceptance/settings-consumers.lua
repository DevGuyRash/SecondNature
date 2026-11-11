local Fixture=dofile("tests/support/learning_fixture.lua")
local Remaining=dofile("tests/support/remaining_fixture.lua")
do
    local app=fixture(nil,{{id="item:Hammer",kind="item",name="Hammer",claims={{evidence="definition",applicability="matched"}}},
        {id="vehicle:Car",kind="vehicle",name="Car",claims={{evidence="definition",applicability="matched"}}}});settle(app)
    local work=workFor(app)
    work.search={text="Hammer",getText=function(self) return self.text end,setText=function(self,value) self.text=value end}
    work.browser=function(_,_,rows,pick) for _,row in ipairs(rows) do if row.field=="kind" then pick(row);return end end;error("Expected the kind facet") end
    set(app,"search.combine","any");work:showFacets({kind={values={vehicle=1}}});settle(app)
    effect("search.combine","ANY composition returns both the named item and the vehicle facet",app:view().results.total,2)
    set(app,"search.combine","not");work.search.text="Hammer";work:showFacets({kind={values={vehicle=1}}});settle(app)
    effect("search.combine","NOT composition retains the named item while excluding the vehicle facet",resultIds(app),{"item:Hammer"})
    local long="ABCDEFGHIJKLMNOPQ"
    set(app,"search.maxRegexBytes",16)
    local ok,reason=app:dispatch({type="query",text="name MATCHES /"..long.."/"});settle(app)
    effect("search.maxRegexBytes","an expression beyond sixteen bytes is rejected before a match",{accepted=ok,queryError=app:view().results.error~=nil or app:view().queryError~=nil},{accepted=true,queryError=true})
    set(app,"search.maxRegexBytes",32);dispatch(app,{type="query",text="name MATCHES /"..long.."/"});settle(app)
    effect("search.maxRegexBytes","the same seventeen-byte expression fits the larger limit",app:view().results.error==nil and app:view().queryError==nil,true)
end

do
    local records={{id="item:long",kind="item",name=string.rep("A",140).."needle",claims={{evidence="definition",applicability="matched"}}}}
    local app=fixture(nil,records);settle(app);set(app,"search.fuzzy",false);set(app,"search.maxFieldBytes",128)
    dispatch(app,{type="query",text="needle"});settle(app)
    effect("search.maxFieldBytes","a suffix beyond the bounded searchable field is not claimed as a match",app:view().results.total,0)
    set(app,"search.maxFieldBytes",256)
    effect("search.maxFieldBytes","raising the field bound indexes the authored suffix",resultIds(app),{"item:long"})
end

do
    local app,bridge=fixture();settle(app)
    local function processed(preset,ops)
        set(app,"performance.preset",preset);set(app,"performance.maxOps",ops);set(app,"performance.batchMs",2)
        local count=0
        app.scheduler:submit({key="settings-budget-probe",priority=5,cancel=function() end,step=function(n) count=count+n;return {done=false,progress=0} end})
        app:tick();app.scheduler:cancel("settings-budget-probe")
        return count
    end
    effect("performance.maxOps","a fifty-operation tick bounds cooperative background work",processed("balanced",50),50)
    effect("performance.maxOps","a hundred-operation tick permits twice the bounded work",processed("balanced",100),100)
    effect("performance.preset","low overhead halves the authored operation allowance",processed("low_overhead",100),50)
end

do
    local function observed()
        local app,bridge,files=fixture();settle(app);set(app,"memory.dwellSeconds",0)
        bridge.rules=function() return {countSemanticsVerified=true} end
        app:observe(inspection("retention","fixture",0,"initial"));settle(app)
        local revisit=inspection("retention","fixture",1000,"revisit",{["Base.Hammer"]=3});revisit.gameHours=11
        app:observe(revisit);settle(app)
        return app,bridge,files
    end
    local app=observed()
    effect("privacy.observationLog","enabled journal retains the accepted inspection",#app.memory:serialize().containers[app.memory:serialize().order[1]].changes,1)
    set(app,"privacy.observationLog",false)
    effect("privacy.observationLog","disabling the journal removes prior local event detail",#app.memory:serialize().containers[app.memory:serialize().order[1]].changes,0)
    local short=observed();set(short,"storage.retentionDays",7)
    short.memory:maintain({gameHours=179,scopeId="settings-world"},100);short:publish()
    effect("storage.retentionDays","seven game days discard eight-day-old item detail",short.memory:records()[1].properties.retention,"not_retained")
    local long=observed();set(long,"storage.retentionDays",30)
    long.memory:maintain({gameHours=179,scopeId="settings-world"},100);long:publish()
    effect("storage.retentionDays","thirty game days preserve the same old item detail",long.memory:records()[1].properties.retention,"retained")
    local own=observed();local id=own.memory:serialize().order[1]
    dispatch(own,{type="annotateMemory",memoryId=id,ownStorage=true});settle(own)
end

do
    local Routing=require "KnoxAtlas/Routing"
    local function finish(job)
        for _=1,100000 do local r=job.step(128);if r.done then assert(not r.error,r.error);return r.result end end
        error("Consumer route job did not finish")
    end
    local function point(x,y) return {x=x,y=y or 0,z=0,mapId="settings-map"} end
    local function road(id,points,properties) return {id="road:"..id,sourceId="fixture",mapSignature="settings-map",width=8,points=points,properties=properties or {}} end
    local function request(changes,targets)
        local app=fixture();settle(app)
        for key,value in pairs(changes or {}) do set(app,key,value) end
        dispatch(app,{type="createPlan",targets=targets or {{id="finish",point=point(100)}},origin={mode="fixed",point=point(0)}})
        return app:view().plan
    end
    local function calc(roads,plan,context)
        local graph=finish(Routing.graphJob(roads))
        return finish(Routing.calculateJob(graph,plan,context or {})),graph
    end
    local metricRoad=road("measured",{point(0),point(100)},{highway=true,paved=false,surface="gravel",regionId="restricted",secondsPerTile=2,fuelPerTile=0.01,riskPerTile=0.2})
    for _,case in ipairs({{"shortest",100},{"fastest",200},{"fuel",1},{"exposure",20}}) do
        local result=calc({metricRoad},request({["route.objective"]=case[1],["route.uTurnPenalty"]=0}))
        effect("route.objective",case[1].." uses the independently authored per-tile metric",result.cost,case[2])
    end
    for _,case in ipairs({{"route.highways","off",100},{"route.highways","prefer_avoid",200},{"route.surface","any",100},{"route.surface","prefer_paved",150}}) do
        effect(case[1],"the single road has the declared soft-policy cost for "..case[2],calc({metricRoad},request({[case[1]]=case[2]})).cost,case[3])
    end
    for _,case in ipairs({{"route.highways","exclude"},{"route.surface","paved_only"}}) do
        effect(case[1],"a hard road exclusion makes the only route infeasible",calc({metricRoad},request({[case[1]]=case[2]})).feasible,false)
    end
    for _,enabled in ipairs({true,false}) do
        local plan=request({["route.enforceRegions"]=enabled});plan.settings.excludedRegions={"restricted"}
        effect("route.enforceRegions","the authored region exclusion governs feasibility when "..tostring(enabled),calc({metricRoad},plan).feasible,not enabled)
        plan=request({["route.manualBlocks"]=enabled});plan.blocks={{id="closed",x1=40,x2=60,y1=-5,y2=5}}
        effect("route.manualBlocks","the authored closure governs feasibility when "..tostring(enabled),calc({metricRoad},plan).feasible,not enabled)
    end
    local corner={road("east",{point(0),point(50)}),road("north",{point(50),point(50,50)})}
    for _,penalty in ipairs({0,10}) do
        local plan=request({["route.turnPenalty"]=penalty},{{id="corner",point=point(50,50)}})
        effect("route.turnPenalty","one right-angle turn adds its authored cost "..penalty,calc(corner,plan).cost,100+penalty)
    end
    for _,enabled in ipairs({true,false}) do
        local plan=request({["route.allowUTurns"]=enabled,["route.uTurnPenalty"]=15},{{id="out",point=point(100)},{id="back",point=point(0)}})
        local result=calc({metricRoad},plan)
        effect("route.allowUTurns","a required reversal is feasible only when permitted",result.feasible,enabled)
        if enabled then effect("route.uTurnPenalty","one required reversal adds fifteen cost units",result.cost,215) end
    end
    local components={{"route.distanceWeight",100},{"route.timeWeight",200},{"route.fuelWeight",1},{"route.riskWeight",20}}
    for _,component in ipairs(components) do
        local changes={["route.objective"]="balanced"}
        for _,c in ipairs(components) do changes[c[1]]=0 end
        changes[component[1]]=2
        effect(component[1],"a weight of two doubles only its independently specified component",calc({metricRoad},request(changes)).cost,component[2]*2)
    end
    local inferredRoads={road("horizontal",{{x=0,y=0},{x=100,y=0}}),road("vertical",{{x=50,y=-50},{x=50,y=50}})}
    for _,enabled in ipairs({false,true}) do
        local app,bridge=fixture();settle(app)
        bridge.mapJob=function() return {key="local-roads",step=function() return {done=true,result={roads=inferredRoads,roadsById={},coverage={state="fixture"}}} end} end
        set(app,"route.inferConnectivity",enabled);app:attachMap({width=100,height=100});settle(app)
        dispatch(app,{type="createPlan",targets={{id="cross",point={x=50,y=50,mapId="settings-map"}}},origin={mode="fixed",point={x=0,y=0,mapId="settings-map"}}});settle(app)
        effect("route.inferConnectivity","unknown-level crossing connectivity follows explicit opt-in",app:view().plan.calculation.feasible,enabled)
    end
end

do
local Element={}
function Element:setX(value) self.x=value end
function Element:setY(value) self.y=value end
function Element:setWidth(value) self.width=value end
function Element:setHeight(value) self.height=value end
function Element:setTitle(value) self.title=value end
function Element:setText(value) self.text=value end
function Element:setName(value) self.name=value end
function Element:setEnable(value) self.enable=value end
function Element:setRows(value) self.rows=value end
function Element:isFocused() return false end
function Element:getText() return "" end
function Element:getInternalText() return self.internalText or self.text or "" end
function Element:getChildren() return self.children end
function Element:setVisible(value) self.visible=value end
function Element:isReallyVisible() return self.visible~=false end
function Element:isVisible() return self.visible~=false end
function Element:initialise() end
function Element:render() end
function Element:prerender() end
function Element:setStencilRect() end
function Element:clearStencilRect() end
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
function Element:setWantKeyEvents() end
function Element:setWantMouseEvents() end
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

    local UI=require "KnoxAtlas/UI"
    local now=0
    getTimestampMs=function() return now end
    getPlayerScreenWidth=function() return 1280 end;getPlayerScreenHeight=function() return 720 end;getPlayerScreenLeft=function() return 0 end;getPlayerScreenTop=function() return 0 end
    local function attachedApp()
        local app,bridge=fixture();settle(app)
        bridge.call=function(object,name,...) if object and object[name] then return object[name](object,...) end end
        bridge.mapJob=function() return {key="local-roads",step=function() return {done=true,result={roads={},roadsById={},coverage={state="fixture"}}} end} end
        local original=Workspace.layout;Workspace.layout=function() end
        local map=element(0,0,1280,720)
        map.mapAPI={x=0,y=0,zoom=18,booleans={Isometric=true,HideUnvisited=true},
            getBoolean=function(self,key) return self.booleans[key] end,setBoolean=function(self,key,v) self.booleans[key]=v end,
            getCenterWorldX=function(self) return self.x end,getCenterWorldY=function(self) return self.y end,
            getZoomF=function(self) return self.zoom end,setZoom=function(self,v) self.zoom=v end,centerOn=function(self,x,y) self.x=x;self.y=y end}
        local detach=UI.attach(map,app);Workspace.layout=original
        local work=map.children[1];work.form=workFor(app).form;work.releaseFocus=function() end
        work:createChildren()

        return app,work,map,detach,bridge
    end
    local function uiSet(app,key,value) set(app,key,value);UI.update(app) end
    local app,work,map,detach,bridge=attachedApp()
    work.active=true
    local texts={};work.drawText=function(_,text) texts[#texts+1]=text end
    work.header.drawText=work.drawText
    work:prerender();work.header:render();work:render();effect("performance.diagnostics","disabled diagnostics draw only workspace status",#texts,1)
    uiSet(app,"performance.diagnostics",true);texts={};work:prerender();work.header:render();work:render()
    effect("performance.diagnostics","enabled diagnostics add completed and failed job counters",#texts,2)
    uiSet(app,"performance.diagnostics",false);work:prerender()
    uiSet(app,"map.orientation","north");map:prerender();map:render()
    effect("map.orientation","north orientation changes the native map projection",map.mapAPI.booleans.Isometric,false)
    uiSet(app,"map.orientation","isometric");map:prerender();map:render()
    effect("map.orientation","isometric orientation restores the native tilted projection",map.mapAPI.booleans.Isometric,true)
    local Overlay=require "KnoxAtlas/MapOverlay"
    local originalHit=Overlay.hitTest
    Overlay.hitTest=function() return {kind="cluster",point={x=400,y=500}} end
    map.mapAPI.uiToWorldX=function(self,x) return self.x+(x-640)/self.zoom end
    map.mapAPI.uiToWorldY=function(self,_,y) return self.y+(y-360)/self.zoom end
    map.mapAPI.zoomAt=function(self) self.targetZoom=self.zoom+0.5 end
    uiSet(app,"map.reducedMotion",false);map:onMouseUp(150,250)
    effect("map.reducedMotion","normal cluster click requests native animation without changing displayed zoom",{display=map.mapAPI.zoom,target=map.mapAPI.targetZoom},{display=18,target=18.5})
    uiSet(app,"map.reducedMotion",true);map:onMouseUp(150,250)
    effect("map.reducedMotion","reduced cluster click finishes the native half-step immediately",map.mapAPI.zoom,18.5)
    Overlay.hitTest=originalHit
    map.mapAPI.zoom=18;map.mapAPI.x=0;map.mapAPI.y=0
    uiSet(app,"map.panelWidth",250);work:layout()
    effect("map.panelWidth","the results panel uses a 250-pixel preference in a wide map",work.left.width,250)
    uiSet(app,"map.inspectorWidth",260);work:layout()
    effect("map.inspectorWidth","the inspector uses a 260-pixel preference in a wide map",work.right.width,260)
    work.width=600;work:layout()
    effect("map.panelWidth","the results panel shrinks to thirty-six percent on a small map",work.left.width,216)
    effect("map.inspectorWidth","the inspector shrinks to forty percent on a small map",work.right.width,240)
    work.width=1280
    local pending=0
    work.runSearch=function() pending=pending+1;work.pendingText=nil end
    work.width=map.width;work.height=map.height;work.lastRevision=app:view().revision;work.active=true
    uiSet(app,"search.debounceMs",500);work.search.getText=function() return "Hammer" end;work.lastObservedText="Hammer";work.lastRevision=app:view().revision;work.pendingText="Hammer";work.pendingAt=1000
    now=1499;work:prerender();effect("search.debounceMs","typing does not start another search before the chosen delay",pending,0)
    now=1500;work:prerender();effect("search.debounceMs","typing starts the search at the chosen delay",pending,1)
    local oldPlayer=getSpecificPlayer
    getSpecificPlayer=function() return {getVehicle=function() return {} end} end
    uiSet(app,"navigation.drivingFirst",true);work:opened()
    effect("navigation.drivingFirst","opening while driving activates Navigate",app:view().mode,"Navigate")
    local focused
    work.focus=function(_,number) focused=number end
    uiSet(app,"controls.controller","native");work:opened()
    effect("controls.controller","native behavior preserves existing controller focus",nullable(focused),Json.null)
    uiSet(app,"controls.controller","atlas");work:opened()
    effect("controls.controller","Atlas behavior requests workspace focus for this player",focused,0)
    getSpecificPlayer=oldPlayer
    local view=app:view();view.execution={status="active"};view.guidance={maneuver={kind="left",distanceTiles=70}};view.map.position={x=30,y=40}
    now=2000;UI.update(app)
    effect("navigation.follow","follow sends player coordinates to the native map",{x=map.mapAPI.x,y=map.mapAPI.y},{x=30,y=40})
    effect("navigation.autoZoom","a nearby turn increases native zoom by 1.25",map.mapAPI.zoom,19.25)
    uiSet(app,"navigation.autoZoom",false);app:view().execution={status="active"};app:view().guidance=view.guidance;app:view().map.position={x=30,y=40};now=2200;UI.update(app)
    effect("navigation.autoZoom","disabling automatic zoom restores the player's chosen zoom",map.mapAPI.zoom,18)
    uiSet(app,"navigation.follow","browse");app:view().execution={status="active"};app:view().map.position={x=50,y=60};now=2300;UI.update(app)
    effect("navigation.follow","Browse preserves the last native map center",map.mapAPI.x,30)
    uiSet(app,"navigation.recenterSeconds",3);app:view().execution={status="active"};app:view().map.position={x=50,y=60};now=5299;UI.update(app)
    effect("navigation.recenterSeconds","Browse waits for the complete recenter interval",map.mapAPI.x,30)
    now=5300;UI.update(app);effect("navigation.recenterSeconds","the chosen delay resumes player following",map.mapAPI.x,50)
    local fonts={}
    work.drawText=function(_,_,_,_,_,_,_,_,v) fonts[#fonts+1]=v end
    app:view().guidance={maneuver={instruction="Turn left",distanceTiles=30}}
    work.drawTextCentre=function() end;work.tripTotal=0;work.tripArrived=0
    uiSet(app,"navigation.maneuverSize","normal");app:view().guidance={maneuver={instruction="Turn left",distanceTiles=30}};fonts={};work:drawGuidance(work)
    effect("navigation.maneuverSize","normal maneuver instructions use the native small font",fonts[1],UIFont.Small)
    uiSet(app,"navigation.maneuverSize","extra_large");app:view().guidance={maneuver={instruction="Turn left",distanceTiles=30}};fonts={};work:drawGuidance(work)
    effect("navigation.maneuverSize","extra-large maneuver instructions use a larger native font",fonts[1],UIFont.Large)
    bridge.flags.distanceConversion=true;app:publish()
    local drawn={};work.drawText=function(_,text) drawn[#drawn+1]=text end
    uiSet(app,"navigation.units","metric");app:view().guidance={maneuver={instruction="Turn left",distanceTiles=1250}};drawn={};work:drawGuidance(work)
    effect("navigation.units","1250 native horizontal tiles display as 1.3 kilometers",drawn[2],"1.3 km")
    uiSet(app,"navigation.units","imperial");app:view().guidance={maneuver={instruction="Turn left",distanceTiles=1609.344}};drawn={};work:drawGuidance(work)
    effect("navigation.units","1609.344 native horizontal tiles display as one international mile",drawn[2],"1.0 mi")
    local managed={};local handler
    Element.addToUIManager=function(self) managed[self]=true end
    Element.removeFromUIManager=function(self) managed[self]=nil end
    Events={OnKeyPressed={Add=function(value) handler=value end,Remove=function() handler=nil end}}
    ISWorldMap_instance=map;map.playerNum=0
    isCtrlKeyDown=function() return false end;isAltKeyDown=function() return true end;isShiftKeyDown=function() return false end
    for i=10,14 do Keyboard["KEY_F"..i]=i end
    local actions={"controls.open","controls.search","controls.recenter","controls.stop","controls.mark"}
    for i,key in ipairs(actions) do set(app,key,"Alt+F"..(i+9)) end
    local uninstall=UI.install(app)
    local originalSound=getSoundManager;local cues=0
    getSoundManager=function() return {playUISound=function(_,cue) assert(cue=="UISelectListItem");cues=cues+1;return cues end} end
    bridge.flags.guidanceSound=true;set(app,"navigation.sound",true)
    app:view().execution={id="settings-sound",status="active"};app:view().guidance={maneuver={kind="left",distanceTiles=20,edgeId="left"}};now=6000;UI.update(app)
    effect("navigation.sound","enabled native guidance starts one nearby maneuver cue",cues,1)
    now=9000;UI.update(app);effect("navigation.sound","a successful native sound handle deduplicates the maneuver",cues,1)
    set(app,"navigation.sound",false);app:view().execution={id="settings-sound",status="active"};app:view().guidance={maneuver={kind="arrive",distanceTiles=10,stopId="depot"}};now=12000;UI.update(app)
    effect("navigation.sound","muting prevents the pending arrival cue",cues,1)
    getSoundManager=originalSound
    handler(10);effect("controls.open","the rebound shortcut toggles the Atlas workspace",work.active,false)
    handler(10);effect("controls.open","the same shortcut reopens the workspace",work.active,true)
    handler(11);effect("controls.search","the rebound shortcut focuses the native search entry",work.search.focused,true)
    app:view().execution={status="active"};handler(12)
    effect("controls.recenter","the rebound recenter shortcut resumes follow",app:view().settings.values["navigation.follow"],"follow")
    local stopped=0;work.send=function(_,action) if action.type=="pauseTrip" then stopped=stopped+1 end;return true end
    local originalDispatch=app.dispatch;app.dispatch=function(self,action) if action.type=="pauseTrip" then stopped=stopped+1;return true end;return originalDispatch(self,action) end
    handler(13);effect("controls.stop","the rebound pause shortcut requests trip pause once",stopped,1)
    local marked=0;work.waypoint=function() marked=marked+1 end
    handler(14);effect("controls.mark","the rebound waypoint shortcut opens one waypoint action",marked,1)
    map.visible=false
    app:view().execution={status="active",reached={}};app:view().plan={stops={}};app:view().guidance={}
    set(app,"navigation.compact",false);app:view().execution={status="active",reached={}};app:view().plan={stops={}};UI.update(app)
    local panel;for item in pairs(managed) do panel=item end
    effect("navigation.compact","the disabled compact display remains hidden",panel.visible,false)
    set(app,"navigation.compact",true);app:view().execution={status="active",reached={}};app:view().plan={stops={}};UI.update(app)
    effect("navigation.compact","the enabled compact display remains visible outside the map",panel.visible,true)
    map.visible=true;work.active=true
    local road={id="road:shape",explored=true,geometry={{x=0,y=80,z=0},{x=300,y=80,z=0}},anchor={sourceId="fixture",mapSignature="settings-map",contextSignature="shape"}}
    local leg={id="leg-origin>stop-1",fromStopId="origin",toStopId="stop-1",edges={}}
    local mx,my=50,50;local candidates
    map.mapAPI.worldToUIX=function(_,x) return x end;map.mapAPI.worldToUIY=function(_,_,y) return y end
    map.mapAPI.uiToWorldX=function(_,x) return x end;map.mapAPI.uiToWorldY=function(_,_,y) return y end
    map.getMouseX=function() return mx end;map.getMouseY=function() return my end
    work.browser=function(_,_,rows) candidates=rows end
    for _,enabled in ipairs({false,true}) do
        set(app,"controls.shapeDrag",enabled);set(app,"route.roadSectionLength",40)
        app:view().mode="Plan";app:view().plan={revision=1,stops={{id="stop-1"}},settings={},calculation={legs={leg}}}
        app:view().map={roads={road},route={{id=leg.id,geometry={{x=0,y=50,z=0},{x=300,y=50,z=0}}}}}
        candidates=nil;map.dragMoved=false
        mx,my=50,50;map:onMouseDown(mx,my);mx,my=200,80;map:onMouseMove(150,30);if not enabled then map.dragMoved=true end;map:onMouseUp(mx,my)
        effect("controls.shapeDrag","only explicit shaping turns the map drag into a road-choice review",candidates~=nil,enabled)
    end
    effect("route.roadSectionLength","a forty-tile default bounds the released road interval",{math.floor(candidates[1].road.anchor.entry.x*1000000+0.5)/1000000,math.floor(candidates[1].road.anchor.exit.x*1000000+0.5)/1000000},{180,220})
    local preview
    work.previewChange=function(_,edit,scope) preview={edit=edit,scope=scope};return true end
    for _,row in ipairs({{"route.roadMode","avoid"},{"route.roadDirection","reverse"},{"route.recalculationScope","remaining"}}) do set(app,row[1],row[2]) end
    app:view().plan={revision=1,stops={{id="stop-1"}},settings={},calculation={legs={leg}}};app:view().map={roads={road}}
    local form=work.form;work.form=function(self,...) local sheet=form(self,...);sheet.controls={};return sheet end
    work:editRoad(road,leg)
    local input={};for _,row in ipairs(work.dialog.fields) do input[row.key]=row.value end
    work.dialog.actions[1].run(input)
    effect("route.roadMode","new road review authors an avoid constraint",preview.edit.choice.mode,"avoid")
    effect("route.roadDirection","new road review authors reverse traversal",preview.edit.choice.direction,"reverse")
    effect("route.recalculationScope","new road review requests only the chosen remaining-route boundary",preview.scope.kind,"remaining")
    local unqualified
    local memory=Fixture.calibratedMemory(function(value) unqualified=value end,{estimateDisplay="validated_percent"})
    assert(unqualified.probability==nil,"sparse prospective coverage must withhold a percentage")
    local result=Fixture.accept(memory,Fixture.fullSample({visible=true,scopeId="private-fixture-world",
        locator={id="ui-qualified",x=5000,y=200,z=0,objectIndex=1,containerIndex=0,objectType="crate",sprite="fixture-crate",generation="one"},
        identityQuality="verified",origin="natural",containerKind="fixture",containerClass="crate",buildingId="B",
        gameHours=625,sessionMs=625*3600000,sessionId="fixture-session",inspectionId="qualified",
        sync="verified",settled=true,counts={A=1},countSemanticsVerified=true}))
    local forecast=result.forecasts["6_24h"]
    assert(forecast.probability==0.5 and forecast.status=="estimated","balanced training and held-out outcomes must produce the actual qualified producer contract")
    for _,display in ipairs({"qualitative","validated_percent"}) do
        set(app,"respawn.display",display)
        app:view().mode="Memory";app:view().inspector={id="crate",properties={memoryId="crate",forecasts={tools=forecast}}}
        work:sync()
        effect("respawn.display","only the percent preference renders a prospectively qualified half-probability",work.inspectorText:find("50%",1,true)~=nil,display=="validated_percent")
    end
    app:view().inspector.properties.forecasts.tools=unqualified;work:sync()
    effect("respawn.display","the percent preference does not invent a withheld percentage",work.inspectorText:find("50%",1,true)==nil,true)
    uninstall();ISWorldMap_instance=nil
    detach()
end

do
    local function sample(hours,counts,extra)
        local value=inspection("policy","fixture",hours*3600000,"visit-"..hours,counts or {["Base.Hammer"]=hours})
        value.locator.continuitySession="fixture-session";value.locator.replacementToken="one"
        value.gameHours=hours;value.buildingId="B";value.runtimeMode="singleplayer";value.countSemantics="direct_item_entries";value.countsComplete=true;value.countSource="native_direct_entries"
        value.nativeIdentityToken="synthetic-settings-policy-binding"
        value.continuityPolicy="42.22.2_exact_base_IsoObject_v1";value.worldClockGeneration=1
        for key,item in pairs(extra or {}) do value[key]=item end
        return Remaining.fullSample(value)
    end
    local function history(changes,rules,extra)
        local app=fixture();settle(app);set(app,"memory.dwellSeconds",0)
        for key,value in pairs(changes or {}) do set(app,key,value) end
        local first=Remaining.accept(app.memory,sample(1,nil,extra),rules or {})
        local next=Remaining.accept(app.memory,sample(13,nil,extra),rules or {})
        return app,first,next
    end
    for _,enabled in ipairs({true,false}) do
        local app,_,result=history({["respawn.inference"]=enabled})
        effect("respawn.inference","a clean revisit trains only when inference is enabled",result.interval.learning.accepted,enabled)
        app=history({["privacy.learning"]=enabled})
        effect("privacy.learning","private-learning policy permits or withholds the learned generation",app.memory:serialize().learning~=nil,enabled)
        local own,first,revisit=history({["memory.excludeOwnStorage"]=enabled},nil,{ownStorage=true})
        own.memory:annotate(first.containerId,{ownStorage=true})
        revisit=Remaining.accept(own.memory,sample(25),{})
        effect("memory.excludeOwnStorage","annotated own storage trains only when exclusion is off",revisit.interval.learning.accepted,not enabled)
    end
    local rules={signature="fixed-rules",properties={intervalHours={value=12,source="verified_session_property",verified=true}},schedule={verified=true,family="periodic",timeBasis="game_hours",phaseHours=0}}
    local app,first=history(nil,rules)
    local function container(memory,id)
        for _,row in ipairs(memory:records()) do if row.kind=="memory_container" and row.properties.memoryId==id then return row.properties end end
        error("Expected inspected container")
    end
    effect("respawn.directProperties","verified periodic rules constrain the next possible refresh",container(app.memory,first.containerId).ruleStatus.firstPossibleGameHours,24)
    set(app,"respawn.directProperties",false)
    effect("respawn.directProperties","turning direct rules off removes the schedule claim",container(app.memory,first.containerId).ruleStatus.status,"disabled")
    for _,policy in ipairs({"strict","balanced"}) do
        local _,_,revisit=history({["respawn.contamination"]=policy},nil,{identityQuality="composed",origin="unknown",contamination={}})
        effect("respawn.contamination","uncertain natural history follows the explicit "..policy.." evidence policy",revisit.interval.learning.accepted,policy=="balanced")
    end
    local hypotheses={signature="hypotheses",hypotheses={}}
    for i=1,20 do hypotheses.hypotheses[i]={id="candidate-"..i,threshold=i} end
    app=history({["respawn.maxHypotheses"]=16},hypotheses)
    effect("respawn.maxHypotheses","twenty supplied mechanics candidates are bounded to sixteen",#app.memory:summary().learning.mechanics.hypotheses,16)
    app=history({["respawn.maxHypotheses"]=32},hypotheses)
    effect("respawn.maxHypotheses","a larger bound retains all twenty independently supplied candidates",#app.memory:summary().learning.mechanics.hypotheses,20)
    for _,days in ipairs({30,60}) do
        app=history({["storage.aggregateDays"]=days,["storage.retentionDays"]=365})
        app.memory:maintain({gameHours=800},100)
        effect("storage.aggregateDays","aggregate lifetime retires a generation at thirty-three game days only for the shorter policy",app.memory:serialize().learning~=nil,days==60)
    end
    app,first=history();app.memory:annotate(first.containerId,{reminderGameHours=48})
    effect("memory.reminders","disabled reminders produce no notification",#app.memory:dueReminders({gameHours=48},100).notifications,0)
    set(app,"memory.reminders",true)
    effect("memory.reminders","enabling reminders delivers the retained due reminder",#app.memory:dueReminders({gameHours=48},100).notifications,1)
    effect("respawn.notificationHours","the default twelve-hour spacing suppresses an early repeat",#app.memory:dueReminders({gameHours=54},100).notifications,0)
    set(app,"respawn.notificationHours",6)
    effect("respawn.notificationHours","six-hour spacing permits the due repeat at its exact boundary",#app.memory:dueReminders({gameHours=54},100).notifications,1)
end

do
    for _,enabled in ipairs({true,false}) do
        local app,_,files=fixture();settle(app);set(app,"library.autosave",enabled)
        dispatch(app,{type="createPlan",targets={{id="waypoint:depot",point={x=100,y=0,z=0,mapId="settings-map"}}},origin={mode="fixed",point={x=0,y=0,z=0,mapId="settings-map"}}})
        app:flush();settle(app)
        local restored=fixture(files);settle(restored)
        effect("library.autosave","draft recovery follows the explicit unfinished-draft preference",restored:view().plan~=nil,enabled)
    end
    local app,bridge=fixture();settle(app);set(app,"library.autosaveSeconds",2);app:flush();settle(app)
    local start=app:view().clock.sessionMs
    bridge.advance=function() end
    dispatch(app,{type="createPlan",targets={{id="waypoint:depot",point={x=100,y=0,z=0,mapId="settings-map"}}},origin={mode="fixed",point={x=0,y=0,z=0,mapId="settings-map"}}})
    bridge.sessionMs=start+1999;app:tick()
    effect("library.autosaveSeconds","automatic draft persistence waits until the chosen two-second delay",app.storage:load("draft")==nil,true)
    bridge.sessionMs=start+2000;app:tick();bridge.advance=function(self) self.sessionMs=self.sessionMs+50 end;settle(app)
    effect("library.autosaveSeconds","automatic persistence stores the draft at the two-second boundary",app.storage:load("draft").plan.stops[1].target.x,100)
    local work=workFor(app)
    local replacements=0
    set(app,"library.confirmReplace",true);work:replaceDraft(function() replacements=replacements+1 end)
    effect("library.confirmReplace","unsaved replacement waits at the explicit review",replacements,0)
    set(app,"library.confirmReplace",false);work:replaceDraft(function() replacements=replacements+1 end)
    effect("library.confirmReplace","disabling confirmation permits the requested replacement",replacements,1)
    work.addTripReview=function() end
    set(app,"library.startMode","resume");work:startTrip()
    effect("library.startMode","resume preference puts the existing trip action first",work.dialog.actions[1].label,"Resume this trip")
    set(app,"library.startMode","new");work:startTrip()
    effect("library.startMode","new-trip preference puts the progress-reset action first",work.dialog.actions[1].label,"Start new trip")
    for _,enabled in ipairs({false,true}) do
        set(app,"library.exportProgress",enabled);set(app,"privacy.includePrivateNames",enabled)
        work:exportData("plan")
        effect("library.exportProgress","route export review starts with the requested progress policy",field(work,"includeExecution").value,enabled)
        effect("privacy.includePrivateNames","export review starts with the requested private-name policy",field(work,"privateNames").value,enabled)
    end
    set(app,"privacy.redactExport",true);dispatch(app,{type="export",kind="settings"})
    local data=assert(Json.decode(app:view().exportText))
    effect("privacy.redactExport","default exported settings omit the private profile name",nullable(data.values["privacy.profile"]),Json.null)
    set(app,"privacy.redactExport",false);dispatch(app,{type="export",kind="settings"})
    data=assert(Json.decode(app:view().exportText))
    effect("privacy.redactExport","explicitly retained profile identity reaches the exported document",data.values["privacy.profile"],"default")
end

do
    local function point(x,y) return {x=x,y=y or 0,z=0,mapId="settings-map"} end
    local function routeApp(changes,targets,properties)
        local app,bridge=fixture();settle(app)
        bridge.mapJob=function()
            local road={id="road:main",sourceId="fixture",mapSignature="settings-map",width=8,points={point(0),point(120)},properties=properties or {}}
            return {key="local-roads",step=function() return {done=true,result={roads={road},roadsById={[road.id]=road},coverage={state="fixture"}}} end}
        end
        bridge.riskCellTiles=function() return 8 end
        bridge.staticPopulationAt=function() return 255 end
        for key,value in pairs(changes or {}) do set(app,key,value) end
        app:attachMap({width=1280,height=720});settle(app)
        dispatch(app,{type="createPlan",targets=targets or {{id="waypoint:end",point=point(100)}},origin={mode="fixed",point=point(0)}});settle(app)
        return app,bridge
    end
    for _,enabled in ipairs({false,true}) do
        local app=routeApp({["route.objective"]="exposure",["route.staticRisk"]=enabled})
        effect("route.staticRisk","static priors make exposure usable only after explicit opt-in",app:view().plan.calculation.feasible,enabled)
    end
    for _,prior in ipairs({0,2}) do
        local app=routeApp({["route.objective"]="exposure",["route.observedRisk"]=false,["route.unknownRiskPrior"]=prior})
        effect("route.unknownRiskPrior","unseen exposure remains unavailable without an explicit positive assumption",app:view().plan.calculation.feasible,prior>0)
        if prior>0 then effect("route.unknownRiskPrior","a two-per-tile assumption charges two hundred for one hundred tiles",app:view().plan.calculation.cost,200) end
    end
    for _,enabled in ipairs({false,true}) do
        local app,bridge=routeApp({["route.objective"]="exposure",["route.observedRisk"]=enabled,["route.unknownRiskPrior"]=1})
        local sightings={};for x=0,112,8 do sightings[#sightings+1]=point(x,0) end
        app.risk:observe({scopeId="settings-world",mapSignature="settings-map",rulesSignature="settings-rules",gameHours=10,cellTiles=8,source="native_player_spotted_list",sightings=sightings},{observedRisk=true})
        dispatch(app,{type="calculate"});settle(app)
        effect("route.observedRisk","observed cells replace the explicit unknown prior only when enabled",app:view().plan.calculation.cost<100,enabled)
    end
    local app,bridge=routeApp({["route.objective"]="exposure",["route.observedRisk"]=true,["route.unknownRiskPrior"]=1,["route.riskLifetime"]=1})
    local sightings={};for x=0,112,8 do sightings[#sightings+1]=point(x) end
    app.risk:observe({scopeId="settings-world",mapSignature="settings-map",rulesSignature="settings-rules",gameHours=8,cellTiles=8,source="native_player_spotted_list",sightings=sightings},{observedRisk=true})
    dispatch(app,{type="calculate"});settle(app)
    local short=app:view().plan.calculation.cost
    dispatch(app,{type="editPlan",edit={type="settings",settings={["route.riskLifetime"]=24}}});settle(app)
    effect("route.riskLifetime","a longer lifetime retains more influence from a two-hour-old sighting",math.abs(100-app:view().plan.calculation.cost)>math.abs(100-short),true)
    for _,order in ipairs({"manual","preview_optimization"}) do
        app=routeApp({["route.order"]=order,["route.uTurnPenalty"]=0},{{id="waypoint:far",point=point(100)},{id="waypoint:near",point=point(20)}})
        local view=app:view()
        effect("route.order","the initial route keeps authored stop order for "..order,{view.plan.stops[1].targetId,view.plan.stops[2].targetId},{"waypoint:far","waypoint:near"})
        effect("route.order","optimization preference creates a separate preview rather than applying it",view.preview~=nil,order=="preview_optimization")
        if view.preview then effect("route.order","the proposed order visits the nearer stop first",{view.preview.plan.stops[1].targetId,view.preview.plan.stops[2].targetId},{"waypoint:near","waypoint:far"}) end
    end
    local function roadPreview(changes,targets)
        local current=routeApp(changes,targets)
        local editor=workFor(current);local original=editor.form
        editor.form=function(self,...) local sheet=original(self,...);sheet.controls={};return sheet end
        local road={id="road:main",geometry={point(0),point(120)},anchor={sourceId="fixture",mapSignature="settings-map"}}
        editor:editRoad(road,current:view().plan.calculation.legs[1])
        local input={};for _,row in ipairs(editor.dialog.fields) do input[row.key]=row.value end
        assert(editor.dialog.actions[1].run(input)~=false,editor.status);settle(current)
        return current:view().preview.calculation
    end
    for _,mode in ipairs({"avoid","prefer"}) do
        local result=roadPreview({["route.roadMode"]=mode,["route.roadSectionLength"]=40,["route.uTurnPenalty"]=0})
        effect("route.roadMode","the new "..mode.." road default governs actual route feasibility",result.feasible,mode=="prefer")
        if mode=="prefer" then effect("route.roadMode","the preferred forty-tile interval discounts eight cost units",result.cost,92) end
    end
    for _,direction in ipairs({"forward","reverse"}) do
        local result=roadPreview({["route.roadMode"]="must",["route.roadDirection"]=direction,["route.roadSectionLength"]=40,["route.uTurnPenalty"]=0})
        effect("route.roadDirection","the new "..direction.." traversal changes the required itinerary",result.distanceTiles,direction=="forward" and 100 or 180)
    end
    for _,scope in ipairs({"selectedLeg","remaining"}) do
        local result=roadPreview({["route.roadMode"]="prefer",["route.recalculationScope"]=scope,["route.roadSectionLength"]=40},{{id="waypoint:first",point=point(100)},{id="waypoint:second",point=point(110)}})
        effect("route.recalculationScope","the "..scope.." default controls the actual recomputed leg boundary",#result.changedLegIds,scope=="selectedLeg" and 1 or 2)
    end
    app,bridge=routeApp(nil,nil,{highway=true})
    dispatch(app,{type="savePlan",name="Private route"});settle(app)
    local savedId=app:view().plan.id
    dispatch(app,{type="startTrip",mode="new"});settle(app);dispatch(app,{type="pauseTrip"})
    local exportWork=workFor(app)
    for _,enabled in ipairs({false,true}) do
        set(app,"library.exportProgress",enabled);set(app,"privacy.includePrivateNames",enabled)
        exportWork:exportData("plan")
        local input={};for _,row in ipairs(exportWork.dialog.fields) do input[row.key]=row.value end
        exportWork.dialog.actions[1].run(input)
        local exported=assert(Json.decode(app:view().exportText))
        effect("library.exportProgress","export review includes eligible paused progress only on request",exported.execution~=nil,enabled)
        effect("privacy.includePrivateNames","export review includes authored route names only on request",exported.plan.name~=nil,enabled)
    end
    set(app,"route.highways","exclude")
    for _,policy in ipairs({"saved","current"}) do
        set(app,"library.loadSettings",policy)
        dispatch(app,{type="loadPlan",planId=savedId,discardDraft=true});settle(app)
        effect("library.loadSettings","loading "..policy.." preferences changes actual highway feasibility",app:view().preview.calculation.feasible,policy=="saved")
    end
    local work=workFor(app);work.addTripReview=function() end
    local removed=0;local nativeDispatch=app.dispatch
    app.dispatch=function(self,action) if action.type=="deletePlan" then removed=removed+1;return true end;return nativeDispatch(self,action) end
    for _,confirm in ipairs({true,false}) do
        set(app,"library.confirmDelete",confirm);work:libraryActions(app:view().library[1])
        work.dialog.actions[3].run();for _,action in ipairs(work.dialog.actions) do if action.label=="Delete" then action.run();break end end
        effect("library.confirmDelete","deletion reaches the explicit command only with confirmation disabled",removed,confirm and 0 or 1)
    end
end

do
    local app=fixture();settle(app);set(app,"performance.preset","balanced");set(app,"performance.maxOps",1000)
    local function processed(ms)
        set(app,"performance.batchMs",ms)
        local clock,count=0,0
        app.scheduler.clock=function() return clock end
        app.scheduler:submit({key="settings-clock",priority=1,stepBudget=1,step=function() count=count+1;clock=clock+0.25;return {done=false} end})
        app:tick();app.scheduler:cancel("settings-clock")
        return count
    end
    effect("performance.batchMs","half a millisecond permits two independently timed quarter-millisecond slices",processed(0.5),2)
    effect("performance.batchMs","one millisecond permits four independently timed quarter-millisecond slices",processed(1),4)
end

do
    local function packFixture()
        local native={{id="item:Fixture.Hammer",kind="item",name="Native hammer",claims={{evidence="definition",applicability="matched"}}}}
        local app,bridge=fixture(nil,native);settle(app)
        local data={reads=0,wall=100000,broken=false,padding=""}
        bridge.mods={"SettingsPack"}
        local manifest={schema=1,providerId="settings_pack",lineageId="fixture-settings",datasetVersion="one",attribution="Synthetic settings fixture",license="Synthetic fixture permission",
            accessStatus="approved",cache={retentionAllowed=true},coordinateSpec={frame="pz-world-tiles"},compatibility={builds={"fixture-build"},maps={"settings-map"}},
            domains={"definitions","labels"},segments={"media/knoxatlas/data.json"}}
        local records={{id="item:Fixture.Hammer",kind="item",name="Snapshot hammer",claims={{evidence="definition",applicability="matched"}}},
            {id="item:Fixture.PackOnly",kind="item",name="Pack-only definition",claims={{evidence="definition",applicability="matched"}}}}
        bridge.readModFile=function(_,_,path)
            if path=="media/knoxatlas/manifest.json" then return assert(Json.encode(manifest)) end
            if path==manifest.segments[1] then data.reads=data.reads+1;return data.broken and "{" or assert(Json.encode({records=records,padding=data.padding},{maxBytes=3000000,maxString=2000000})) end
            return nil,"not_found"
        end
        bridge.clock=function(self) return {sessionMs=self.sessionMs,wallMs=data.wall,gameHours=10} end
        bridge.wallNow=function() return data.wall end
        app:refreshSources("manual");settle(app)
        dispatch(app,{type="setSource",sourceId="settings_pack",enabled=true});settle(app)
        return app,bridge,data
    end
    local function packCount(app)
        dispatch(app,{type="query",text='id = "item:Fixture.PackOnly"'});settle(app);return app:view().results.total
    end
    local app,bridge,data=packFixture()
    effect("providers.enabled","an explicitly enabled installed pack contributes its definition",packCount(app),1)
    set(app,"providers.enabled",false);effect("providers.enabled","the global off switch removes the pack contribution",packCount(app),0)
    set(app,"providers.enabled",true)
    for _,precedence in ipairs({"local_first","supplementary"}) do
        set(app,"providers.precedence",precedence)
        dispatch(app,{type="query",text='id = "item:Fixture.Hammer"'});settle(app)
        effect("providers.precedence","the source policy selects the actual visible label for "..precedence,app:view().results.rows[1].name,precedence=="local_first" and "Native hammer" or "Snapshot hammer")
    end
    for _,policy in ipairs({"manual","interval"}) do
        set(app,"providers.refreshPolicy",policy);data.wall=data.wall+25*3600000
        local before=data.reads;app:refreshSources("interval");settle(app)
        effect("providers.refreshPolicy","interval checks read a due segment only for the interval policy",data.reads>before,policy=="interval")
    end
    set(app,"providers.refreshPolicy","interval");set(app,"providers.intervalHours",2)
    data.wall=data.wall+3600000;local before=data.reads;app:refreshSources("interval");settle(app)
    effect("providers.intervalHours","a two-hour interval preserves the cache at one hour",data.reads,before)
    data.wall=data.wall+3600000;app:refreshSources("interval");settle(app)
    effect("providers.intervalHours","the segment refreshes at the two-hour boundary",data.reads>before,true)
    data.broken=true;app:refreshSources("manual");settle(app)
    effect("providers.stalePolicy","label policy retains the last valid pack after a failed read",packCount(app),1)
    set(app,"providers.stalePolicy","hide");effect("providers.stalePolicy","hide policy removes stale pack records without deleting its cache",packCount(app),0)
    app,bridge,data=packFixture();data.padding=Json.array();for i=1,1100 do data.padding[i]=string.rep("x",1000) end
    dispatch(app,{type="purgePublic"});settle(app)
    set(app,"providers.maxPackMiB",1);app:refreshSources("manual");settle(app)
    effect("providers.maxPackMiB","one-MiB segment limit withholds an oversized newly checked snapshot",packCount(app),0)
    set(app,"providers.maxPackMiB",2)
    effect("providers.maxPackMiB","two-MiB segment limit admits the same authored snapshot",packCount(app),1)
end

do
    local Routing=require "KnoxAtlas/Routing"
    local Navigation=require "KnoxAtlas/Navigation"
    local function finish(job)
        for _=1,100000 do local r=job.step(128);if r.done then assert(not r.error,r.error);return r.result end end
        error("Navigation consumer did not finish")
    end
    local function point(x,y) return {x=x,y=y or 0,z=0,mapId="settings-map"} end
    local graph=finish(Routing.graphJob({{id="road:main",sourceId="fixture",mapSignature="settings-map",points={point(0),point(100)},width=8}}))
    local app=fixture();settle(app)
    dispatch(app,{type="createPlan",targets={{id="waypoint:finish",point=point(100)}},origin={mode="fixed",point=point(0)}})
    local plan=app:view().plan
    local calculation=finish(Routing.calculateJob(graph,plan,{}))
    local function updates(changes,position,times)
        for key,value in pairs(changes) do dispatch(app,{type="setSetting",key=key,value=value,scope="world"}) end
        local execution=assert(Navigation.start(plan,calculation,{id="settings-world"},"new"));local reason
        for _,time in ipairs(times) do
            execution,_,reason=Navigation.update(execution,calculation,{position=position,navigationSettings=app:view().settings.values}, {sessionMs=time,gameHours=10})
        end
        return execution,reason
    end
    for _,radius in ipairs({2,20}) do
        local execution=updates({["navigation.arrivalRadius"]=radius},point(90),{0,200,400,600,800,1000})
        effect("navigation.arrivalRadius","a position ten tiles away arrives only inside the chosen radius",execution.reached[plan.stops[1].id]~=nil,radius==20)
    end
    for _,tolerance in ipairs({5,30}) do
        local _,reason=updates({["navigation.rerouteDistance"]=tolerance,["navigation.rerouteDelay"]=0.5},point(30,10),{0,250,500,750})
        effect("navigation.rerouteDistance","ten-tile lateral movement requests rerouting only beyond its tolerance",reason=="deviation",tolerance==5)
    end
    local _,early=updates({["navigation.rerouteDistance"]=5,["navigation.rerouteDelay"]=2},point(30,10),{0,500,1000,1500,2000,2499})
    effect("navigation.rerouteDelay","a sustained deviation waits for two complete seconds",nullable(early),Json.null)
    local _,due=updates({["navigation.rerouteDistance"]=5,["navigation.rerouteDelay"]=2},point(30,10),{0,500,1000,1500,2000,2500})
    effect("navigation.rerouteDelay","a sustained deviation requests recalculation at its exact delay",due,"deviation")
    local current={definition="Base.Narrow",minWidth=4,towing=false,towed=false}
    local bridge=app.bridge
    bridge.vehicleProfile=function(_,id) if id=="Base.Wide" then return {definition=id,minWidth=10,towing=false,towed=false} elseif id=="Base.Narrow" then return current end end
    plan.vehicleProfile={};plan.settings={}
    local function vehicleRoute() return finish(Routing.calculateJob(graph,plan,app:context(plan,{position=point(0),vehicle=current}))) end
    set(app,"vehicle.manualProfile","Base.Wide")
    set(app,"vehicle.autoDetect",true)
    effect("vehicle.autoDetect","auto-detection uses the current narrow car on the eight-tile road",vehicleRoute().feasible,true)
    set(app,"vehicle.autoDetect",false)
    effect("vehicle.autoDetect","manual planning uses the selected wide vehicle and rejects the narrow road",vehicleRoute().feasible,false)
    set(app,"vehicle.manualProfile","Base.Narrow")
    effect("vehicle.manualProfile","choosing a narrow manual definition restores actual route feasibility",vehicleRoute().feasible,true)
    local trailerGraph=finish(Routing.graphJob({{id="road:trailer",points={point(0),point(100)},width=8,properties={noTrailers=true}}}))
    for _,trailer in ipairs({"none","manual"}) do
        set(app,"vehicle.trailer",trailer)
        effect("vehicle.trailer","the explicit "..trailer.." assumption governs the no-trailer restriction",finish(Routing.calculateJob(trailerGraph,plan,app:context(plan,{position=point(0),vehicle=current}))).feasible,trailer=="none")
    end
end

do
    local records={{id="item:tool",kind="item",name="Hammer",claims={{evidence="definition",applicability="matched"}}},
        {id="container:tools",kind="container",name="Hammer crate",claims={{evidence="placement",applicability="matched"}}}}
    local app,_,files=fixture(nil,records);settle(app);set(app,"search.rememberFilters",false);set(app,"search.scope","container");app:flush();settle(app)
    local restored=fixture(files,records);settle(restored);dispatch(restored,{type="query",text="Hammer"});settle(restored)
    effect("search.scope","a fresh container-scoped search excludes matching item definitions",resultIds(restored),{"container:tools"})
    set(app,"search.scope","entity");app:flush();settle(app)
    restored=fixture(files,records);settle(restored);dispatch(restored,{type="query",text="Hammer"});settle(restored)
    local ids=resultIds(restored);table.sort(ids)
    effect("search.scope","a fresh entity-scoped search retains both matching kinds",ids,{"container:tools","item:tool"})
end

do
    local Bridge=require "KnoxAtlas/Bridge"
    local oldPlayer,oldLoot,oldInstance=getSpecificPlayer,getPlayerLoot,instanceof
    local oldCell,oldTimestamp,oldGameTime,oldPaused=getCell,getTimestampMs,getGameTime,isGamePaused
    local rawMs=0
    getTimestampMs=function() return rawMs end
    getGameTime=function() return {getWorldAgeHours=function() return 10 end} end
    isGamePaused=function() return false end
    local player={};local loot={isCollapsed=false,inventoryPane={isVisible=function() return true end,isReallyVisible=function() return true end},isVisible=function() return true end,isReallyVisible=function() return true end}
    getSpecificPlayer=function() return player end;getPlayerLoot=function() return loot end
    instanceof=function(object,class) return object and object.nativeClass==class or false end
    local square={getX=function() return 100 end,getY=function() return 200 end,getZ=function() return 0 end}
    local chunk={}
    square.getChunk=function() return chunk end
    getCell=function() return {getGridSquare=function(_,x,y,z) if x==100 and y==200 and z==0 then return square end end} end
    local parent={nativeClass="BaseVehicle",getObjectIndex=function() return -1 end,getMovingObjectIndex=function() return 0 end,getCurrentSquare=function() return square end,isRemovedFromWorld=function() return false end}
    local container={getType=function() return "TruckBed" end,getParent=function() return parent end,isVehiclePart=function() return true end,isInCharacterInventory=function() return false end,getItems=function() return {size=function() return 0 end} end}
    local part={getIndex=function() return 0 end,getVehicle=function() return parent end,getItemContainer=function() return container end}
    parent.getPartByIndex=function() return part end;container.getVehiclePart=function() return part end;square.getMovingObjects=function() return {parent} end
    loot.inventoryPane.inventory=container
    local bridge=Bridge.new(0);bridge.scopeId="settings-world";bridge.gameHours=10
    local app=fixture();settle(app);set(app,"memory.dwellSeconds",0);set(app,"memory.settleMs",1000)
    bridge:beginInspection(container)
    effect("memory.settleMs","a newly opened inventory waits for settling",bridge:inventoryObservation(app:view().settings.values).derivedSettledSample==nil,true)
    bridge.sessionMs=800;rawMs=800
    bridge:inventoryObservation(app:view().settings.values)
    bridge.sessionMs=999;rawMs=999
    effect("memory.settleMs","the inspection remains unavailable before the chosen interval",bridge:inventoryObservation(app:view().settings.values).derivedSettledSample==nil,true)
    bridge.sessionMs=1000;rawMs=1000
    effect("memory.settleMs","the stable inventory becomes observable at the chosen interval",bridge:inventoryObservation(app:view().settings.values).derivedSettledSample~=nil,true)
    bridge:shutdown()
    getSpecificPlayer,getPlayerLoot,instanceof=oldPlayer,oldLoot,oldInstance
    getCell,getTimestampMs,getGameTime,isGamePaused=oldCell,oldTimestamp,oldGameTime,oldPaused
end

do
    local app=fixture();settle(app);set(app,"memory.dwellSeconds",0)
    local counts={};for i=1,2048 do counts["Fixture."..string.rep("x",480)..i]=1 end
    local accepted=app.memory:accept(inspection("large-detail","fixture",0,"first",counts),{})
    assert(accepted.changed)
    effect("storage.observationMiB","the normal detail budget retains one large inspected snapshot",app.memory:serialize().containers[accepted.containerId].contentsRemembered,true)
    set(app,"storage.observationMiB",4)
    effect("storage.observationMiB","lower detail pressure discards counts while retaining inspection",{detail=app.memory:serialize().containers[accepted.containerId].contentsRemembered==true,inspected=app.memory:summary().inspectedKnownContainers},{detail=false,inspected=1})
    app=fixture();settle(app);set(app,"memory.dwellSeconds",0)
    for i=1,160 do
        local sample=inspection("aggregate-"..i,"fixture",i,"first",{["Base.Hammer"]=1});sample.locator.x=i
        app.memory:accept(sample,{})
    end
    local before=app.memory:summary().storage.aggregateBytes
    assert(before>2*1048576,"The independent pressure fixture must exceed the smaller aggregate budget")
    set(app,"storage.aggregateMiB",2)
    effect("storage.aggregateMiB","the smaller aggregate budget retires model data under actual pressure",app.memory:summary().storage.aggregateBytes<=2*1048576,true)
    effect("storage.aggregateMiB","aggregate pressure preserves all inspected summaries",app.memory:summary().inspectedKnownContainers,160)
end

do
    local function finish(job)
        for _=1,100000 do local r=job.step(256);if r.done then assert(not r.error,r.error);return r.result end end
        error("Cache consumer did not finish")
    end
    local app,_,files=fixture();settle(app)
    app.publicStore=app.storage
    finish(app.storage:saveJob("library",{schema=1,plans={{id="saved",name="Protected private route"}}}))
    finish(app.publicStore:saveJob("public_graph",{schema=1,label="Small compatible graph"}))
    local publicRoot
    for path in pairs(files) do publicRoot=publicRoot or path:match("^(KnoxAtlas/public/[^/]+/)") end
    assert(publicRoot)
    for _,kind in ipairs({"public_catalog","public_packs","public_calculations"}) do
        for segment=1,90 do files[publicRoot..kind..".a."..string.format("%03d",segment)..".part.txt"]=string.rep("x",65536) end
    end
    set(app,"storage.cacheMiB",32)
    effect("storage.cacheMiB","a thirty-two-MiB cache retains the authored seventeen-MiB public fixture",app.publicStore:resources().bytes>16*1048576,true)
    set(app,"storage.cacheMiB",16)
    effect("storage.cacheMiB","the sixteen-MiB setting evicts owned public bytes down to its quota",app.publicStore:resources().bytes<=16*1048576,true)
    effect("storage.cacheMiB","public quota enforcement preserves the named private route",app.storage:load("library").plans[1].name,"Protected private route")
end

do
    local records={}
    for i=1,2500 do
        records[i]={id="item:budget"..i,kind="item",name=string.rep("A",2030)..i,
            properties={description=string.rep("B",2030)..i,notes=string.rep("C",2030)..i},claims={{evidence="definition",applicability="matched"}}}
    end
    local seed,_,files=fixture();settle(seed);set(seed,"search.fuzzy",false);set(seed,"storage.ramMiB",32);seed:flush();settle(seed)
    local small=fixture(files,records);settle(small);dispatch(small,{type="query",text=""});settle(small)
    local count=small:view().results.total
    effect("storage.ramMiB","the smaller metadata budget reports its refused public corpus",#small:view().diagnostics.messages>0,true)
    set(seed,"storage.ramMiB",128);seed:flush();settle(seed)
    local large=fixture(files,records);settle(large);dispatch(large,{type="query",text=""});settle(large)
    effect("storage.ramMiB","the larger working budget admits more independently authored records",large:view().results.total>count,true)
end

do
    local Routing=require "KnoxAtlas/Routing"
    local function finish(job)
        for _=1,100000 do local r=job.step(256);if r.done then assert(not r.error,r.error);return r.result end end
        error("Optimization consumer did not finish")
    end
    local function point(x) return {x=x,y=0,z=0,mapId="settings-map"} end
    local graph=finish(Routing.graphJob({{id="road:main",points={point(0),point(120)},width=8}}))
    local targets={};for _,x in ipairs({90,10,100,20,80,30,70,40}) do targets[#targets+1]={id="waypoint:"..x,point=point(x)} end
    local app=fixture();settle(app);set(app,"route.optimizeSweeps",1);set(app,"route.uTurnPenalty",0)
    dispatch(app,{type="createPlan",targets=targets,origin={mode="fixed",point=point(0)}})
    local result=finish(Routing.optimizeJob(graph,app:view().plan,{}))
    effect("route.optimizeSweeps","one sweep considers at most eight times seven relocation proposals",result.attempts<=56,true)
    effect("route.optimizeSweeps","the bounded optimizer still proposes a shorter feasible itinerary",result.feasible and result.calculation.distanceTiles<520,true)
end

do
    local Learning=require "KnoxAtlas/Learning"
    local Tracker=require "KnoxAtlas/TravelTracker"
    local app,bridge=fixture();settle(app)
    local vehicle={id="car",definition="Base.FixtureCar",minWidth=4,mass=1000,engineCondition=100,engineRunning=true,
        fuel=40,fuelCapacity=100,fuelUnits="l",fuelSynchronization="local",tankId="tank",towing=false,towed=false,parts={Engine=100,GasTank=100}}
    local position={x=0,y=0,z=0,mapId="settings-map"}
    bridge.telemetry=function(self) return {position={x=position.x,y=position.y,z=position.z,mapId=position.mapId},vehicle=vehicle,sessionMs=self.sessionMs,sessionId="travel-fixture",speedKmHour=10} end
    bridge.mapJob=function()
        local road={id="road:main",points={{x=0,y=0,z=0,mapId="settings-map"},{x=100,y=0,z=0,mapId="settings-map"}},width=8,properties={class="road"}}
        return {key="local-roads",step=function() return {done=true,result={roads={road},roadsById={[road.id]=road},coverage={state="fixture"}}} end}
    end
    bridge.clock=function(self) return {sessionMs=self.sessionMs,wallMs=100000+self.sessionMs,gameHours=10,activeSeconds=self.sessionMs/1000,multiplier=1,quality="verified_active_wall"} end
    app:attachMap({width=1280,height=720});settle(app)
    local sample=app.travel:sample(bridge:telemetry(),bridge:clock(),{scopeId="settings-world",rulesSignature="settings-rules",mapSignature="settings-map",roadId="road:main",roadClass="road",mapMatchVerified=true,ambiguous=false})
    local model
    for i=1,5 do
        local report
        model,report=Learning.updateTravel(model,{id="seed-"..i,clusterId="seed-"..i,scopeId="settings-world",sessionId="seed-"..i,
            context=sample.diagnostics.modelContext,completed=true,clockBasis="active_wall",mapMatch="verified",activeSeconds=20,distanceTiles=100,
            sessionStartMs=0,sessionEndMs=20000,fuel={stable=true,start=50,finish=49,quantum=0.01,tankIdStart="tank",tankIdEnd="tank",units="l"}})
        assert(report.accepted,"The independent five-trip producer must accept its measured intervals")
    end
    app.travel=Tracker.new(model)
    local function context() return app:context({vehicleProfile={preference="current"},settings={}},bridge:telemetry()) end
    effect("vehicle.learnTime","five measured twenty-second trips expose a learned driving rate",context().edgeCosts["road:main"].secondsPerTile,0.2)
    effect("vehicle.learnFuel","five validated one-litre intervals expose a learned fuel rate",context().edgeCosts["road:main"].fuelPerTile,0.01)
    set(app,"vehicle.learnTime",false)
    effect("vehicle.learnTime","disabling time learning withholds the driving estimate but preserves fuel",{time=nullable(context().edgeCosts["road:main"].secondsPerTile),fuel=context().edgeCosts["road:main"].fuelPerTile},{time=Json.null,fuel=0.01})
    set(app,"vehicle.learnTime",true);set(app,"vehicle.learnFuel",false)
    effect("vehicle.learnFuel","disabling fuel learning withholds fuel but preserves the driving estimate",{time=context().edgeCosts["road:main"].secondsPerTile,fuel=nullable(context().edgeCosts["road:main"].fuelPerTile)},{time=0.2,fuel=Json.null})
    set(app,"vehicle.learnFuel",true)
    for _,reserve in ipairs({10,50}) do
        set(app,"vehicle.fuelReserve",reserve)
        dispatch(app,{type="createPlan",targets={{id="waypoint:end",point={x=100,y=0,z=0,mapId="settings-map"}}},origin={mode="fixed",point={x=0,y=0,z=0,mapId="settings-map"}}});settle(app)
        effect("vehicle.fuelReserve","the actual route publishes fuel remaining after the chosen reserve",app:view().plan.calculation.usableFuel,reserve==10 and 30 or 0)
    end
    app.execution=nil
    for i=1,120 do position.x=i*0.05;app:tick() end
    set(app,"vehicle.cruiseSpeed",30)
    effect("vehicle.cruiseSpeed","manual cruise uses the observed ten-km/h one-tile-per-second conversion",math.floor(context().cruiseTilesPerSecond*1000000+0.5)/1000000,3)
    set(app,"vehicle.cruiseSpeed",0)
    effect("vehicle.cruiseSpeed","zero manual cruise preserves unavailable unobserved cruising state",nullable(context().cruiseTilesPerSecond),Json.null)
end
