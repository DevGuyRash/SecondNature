local Overlay=require "KnoxAtlas/MapOverlay"
local function effect(key,name,actual,expected)
    equal(actual,expected,key.." consumer "..name)
    print("SETTINGS_EFFECT "..assert(Json.encode({key=key,assertion={facet="change",name="Consumer effect. "..name,
        actual=actual,expected=expected,passed=true,effectContext="Production consumer with synthetic observable inputs. Live gameplay remains pending."}})))
end
local function set(app,key,value)
    dispatch(app,{type="setSetting",key=key,value=value,scope=key=="privacy.profile" and "global" or "world"});settle(app)
end
local function resultIds(app) local ids=Json.array();for _,row in ipairs(app:view().results.rows) do ids[#ids+1]=row.id end;return ids end
local function drawing(app,mapData,mini)
    local calls={labels=Json.array(),clusters=Json.array(),borders=0,lines=0,alphas=Json.array(),white=0}
    local map={width=500,height=300,knoxAtlasMini=mini,mapAPI={worldToUIX=function(_,x) return x end,worldToUIY=function(_,_,y) return y end}}
    function map:drawLine2() calls.lines=calls.lines+1 end
    function map:drawRect() end
    function map:drawRectBorder(_,_,_,_,alpha,r,g,b)
        calls.borders=calls.borders+1;calls.alphas[#calls.alphas+1]=alpha
        if r==1 and g==1 and b==1 then calls.white=calls.white+1 end
    end
    function map:drawText(text) calls.labels[#calls.labels+1]=text end
    function map:drawTextCentre(text) calls.clusters[#calls.clusters+1]=text end
    Overlay.draw(map,{settings=app:view().settings,map=mapData})
    return calls
end
local function marker(name,x,z,extra)
    local m={id=name,point={x=x,y=100,z=z or 0},evidence="placement",explored=true,label=name}
    for k,v in pairs(extra or {}) do m[k]=v end
    return m
end
local app=fixture();settle(app)
local single={floor=0,markers={marker("Depot",50)}}
effect("map.labels","default label is drawn",drawing(app,single).labels,{"Depot"})
set(app,"map.labels",false);effect("map.labels","disabling labels suppresses marker text",drawing(app,single).labels,Json.array())
set(app,"map.labels",true)
set(app,"map.opacity",0.5);effect("map.opacity","opacity reaches the drawing API",drawing(app,single).alphas,{0.5})
set(app,"map.contrast","high");effect("map.contrast","high contrast draws a white evidence outline",drawing(app,single).white,1)
local memoryMarker={floor=0,markers={marker("Remembered crate",50,0,{memory=true})}}
effect("memory.labels","memory label is initially visible",drawing(app,memoryMarker).labels,{"Remembered crate"})
set(app,"memory.labels",false);effect("memory.labels","memory label preference suppresses its text",drawing(app,memoryMarker).labels,Json.array())
local nearby={floor=0,markers={marker("A",50),marker("B",51)}}
effect("map.clustering","two nearby markers form one counted cluster",drawing(app,nearby).clusters,{"2"})
set(app,"map.clustering",false);local separate=drawing(app,nearby)
effect("map.clustering","disabling clustering retains both individual markers",{borders=separate.borders,clusters=#separate.clusters},{borders=2,clusters=0})
local floors={floor=0,markers={marker("Ground",50),marker("Upstairs",150,2)}}
effect("map.floor","native floor preserves ground markers",drawing(app,floors).labels,{"Ground"})
set(app,"map.floor","selected");set(app,"map.selectedFloor",2)
effect("map.floor","selected-floor mode filters to the explicit floor",drawing(app,floors).labels,{"Upstairs"})
effect("map.selectedFloor","floor value selects the upstairs marker",drawing(app,floors).labels,{"Upstairs"})
set(app,"map.selectedFloor",0);effect("map.selectedFloor","changing the explicit floor restores ground markers",drawing(app,floors).labels,{"Ground"})
set(app,"map.floor","native")
local hidden={floor=0,markers={marker("Unexplored static",50,0,{explored=false}),marker("Observed",150,0,{explored=false,evidence="observation"})}}
effect("map.reveal","exploration mode preserves legitimate observations",drawing(app,hidden).labels,{"Observed"})
set(app,"map.reveal","full");effect("map.reveal","Full atlas adds available static markers",drawing(app,hidden).labels,{"Unexplored static","Observed"})
local minimap={floor=0,markers={marker("Depot",50)},route={{geometry={{x=0,y=0,z=0},{x=200,y=0,z=0}},explored=true}}}
local shown=drawing(app,minimap,true)
effect("map.minimapMarkers","enabled minimap marker reaches the renderer",shown.borders,1)
set(app,"map.minimapMarkers",false);local removed=drawing(app,minimap,true)
effect("map.minimapMarkers","marker switch preserves minimap route",{markers=removed.borders,lines=removed.lines},{markers=0,lines=1})
set(app,"map.minimapMarkers",true);set(app,"map.minimapRoute",false);local noRoute=drawing(app,minimap,true)
effect("map.minimapRoute","route switch preserves minimap marker",{markers=noRoute.borders,lines=noRoute.lines},{markers=1,lines=0})
local many={floor=0,markers={}}
for i=1,26 do many.markers[i]=marker("Marker "..i,10+i) end
set(app,"search.markerCap",25);effect("search.markerCap","marker cap bounds drawing without clustering",drawing(app,many).borders,25)
local points={};for i=0,101 do points[#points+1]={x=i,y=0,z=0} end
set(app,"performance.overlayCap",100)
effect("performance.overlayCap","segment cap limits route drawing",drawing(app,{floor=0,route={{geometry=points,explored=true}}}).lines,100)

local records={{id="item:Hammer",kind="item",name="Hammer",aliases={"Mallet"},claims={{evidence="definition",applicability="matched"}}}}
local search=fixture(nil,records);settle(search)
set(search,"search.fuzzy",false)
dispatch(search,{type="query",text="Mallet"});settle(search)
effect("search.aliases","an indexed alternate name is searchable",resultIds(search),{"item:Hammer"})
set(search,"search.aliases",false);effect("search.aliases","disabling aliases removes only the alternate-name match",search:view().results.total,0)
set(search,"search.fuzzy",true);dispatch(search,{type="query",text="hammor"});settle(search)
effect("search.fuzzy","one substituted letter matches the known name",resultIds(search),{"item:Hammer"})
set(search,"search.fuzzy",false);effect("search.fuzzy","disabling fuzzy matching rejects the spelling change",search:view().results.total,0)
set(search,"search.regex",false)
local accepted,reason=search:dispatch({type="query",text="name MATCHES /Hammer/"})
effect("search.regex","disabled regular expressions reject an expression and preserve results",{accepted=accepted,hasReason=type(reason)=="string",total=search:view().results.total},{accepted=false,hasReason=true,total=0})
local manyRecords={};for i=1,25 do manyRecords[i]={id="item:Tool"..i,kind="item",name="Tool "..i,claims={{evidence="definition",applicability="matched"}}} end
local pages=fixture(nil,manyRecords);settle(pages);set(pages,"search.pageSize",10)
dispatch(pages,{type="query",text="Tool"});settle(pages)
effect("search.pageSize","ten rows retain the independently counted twenty-five matches",{rows=#pages:view().results.rows,total=pages:view().results.total},{rows=10,total=25})
set(pages,"search.rememberFilters",true);pages:flush();settle(pages)
local remembered,_,rememberFiles=fixture();settle(remembered)
dispatch(remembered,{type="query",text="Hammer"});settle(remembered);remembered:flush();settle(remembered)
local loaded=fixture(rememberFiles);settle(loaded)
effect("search.rememberFilters","enabled query retention restores the authored query",loaded:view().results.query,"Hammer")
set(remembered,"search.rememberFilters",false);remembered:flush();settle(remembered)
local forgotten=fixture(rememberFiles);settle(forgotten)
effect("search.rememberFilters","disabling query retention clears the next App query",forgotten:view().results.query,"")

local function inspection(id,kind,ms,visit,counts)
    return {visible=true,scopeId="settings-world",locator={id=id,x=10,y=20,z=0,objectIndex=1,containerIndex=0,objectType="crate",sprite="fixture",generation="one"},
        identityQuality="verified",origin="natural",containerKind=kind,containerClass="crate",gameHours=10,sessionMs=ms,sessionId="fixture-session",
        inspectionId=visit,sync="verified",settled=true,counts=counts or {["Base.Hammer"]=2},countSemanticsVerified=true}
end
local dwell=fixture();settle(dwell);set(dwell,"memory.dwellSeconds",2)
dwell:observe(inspection("dwell","fixture",0,"visit"));dwell:observe(inspection("dwell","fixture",1000,"visit"));settle(dwell)
effect("memory.dwellSeconds","two-second dwell rejects a one-second inspection",dwell:view().memory.summary.inspectedKnownContainers,0)
dwell:observe(inspection("dwell","fixture",2000,"visit"));settle(dwell)
effect("memory.dwellSeconds","two-second dwell admits the stable inspected contents",dwell:view().memory.summary.inspectedKnownContainers,1)
for _,entry in ipairs({{"memory.natural","fixture"},{"memory.vehicles","vehicle"},{"memory.corpses","corpse"},{"memory.bags","bag"}}) do
    local memory=fixture();settle(memory);set(memory,"memory.dwellSeconds",0);set(memory,entry[1],false)
    memory:observe(inspection(entry[1],entry[2],0,"first"));settle(memory)
    effect(entry[1],"disabled container category records no inspection",memory:view().memory.summary.inspectedKnownContainers,0)
    set(memory,entry[1],true);memory:observe(inspection(entry[1],entry[2],1000,"second"));settle(memory)
    effect(entry[1],"enabled category accepts the deliberately inspected object",memory:view().memory.summary.inspectedKnownContainers,1)
end
local details=fixture();settle(details);set(details,"memory.dwellSeconds",0)
details:observe(inspection("details","fixture",0,"first"));settle(details)
dispatch(details,{type="query",text="kind = remembered_item"});settle(details)
effect("memory.itemDetail","accepted detail exposes one canonical remembered item",details:view().results.total,1)
set(details,"memory.itemDetail",false);effect("memory.itemDetail","disabling detail removes the remembered item from search",details:view().results.total,0)
effect("memory.itemDetail","disabling detail retains the fact of inspection",details:view().memory.summary.inspectedKnownContainers,1)
set(details,"privacy.learning",false)
effect("privacy.learning","private learning off reports its disabled state",details:view().memory.summary.learning.status,"disabled")

local limit=fixture();settle(limit);set(limit,"route.maxStops",2)
local targets={{id="a",point={x=10,y=0,z=0,mapId="settings-map"}},{id="b",point={x=20,y=0,z=0,mapId="settings-map"}},{id="c",point={x=30,y=0,z=0,mapId="settings-map"}}}
local allowed=limit:dispatch({type="createPlan",targets={targets[1],targets[2]},origin={mode="fixed",point={x=0,y=0,z=0,mapId="settings-map"}}})
effect("route.maxStops","the exact stop limit permits two authored destinations",{accepted=allowed,stops=#limit:view().plan.stops},{accepted=true,stops=2})
local overflow,overflowReason=limit:dispatch({type="addToPlan",targets={targets[3]}})
effect("route.maxStops","overflow leaves the two-stop working plan intact",{accepted=overflow,hasReason=type(overflowReason)=="string",stops=#limit:view().plan.stops},{accepted=false,hasReason=true,stops=2})
print("PASS representative settings consumer effects")
